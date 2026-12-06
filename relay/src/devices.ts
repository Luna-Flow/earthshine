// Devices, connect tickets and the WebSocket entry points. Ownership is the
// barrier: an account sees, connects to and removes only its own devices.

import { bearer, identify, type User } from "./auth";
import { hashToken, newToken, newDeviceId } from "./crypto";
import type { Env } from "./env";
import { BadRequest, error, isWebSocketUpgrade, json, noContent, readJsonObject } from "./http";

const MaxDevicesPerAccount = 50;
const TicketTtlSeconds = 60;
const MaxNameLength = 200;

export interface DeviceRow {
  id: string;
  user_id: string;
  name: string;
  hostname: string | null;
  created_at: number;
}

async function accountOf(request: Request, env: Env): Promise<User | Response> {
  const who = await identify(request, env, false);
  return who.kind === "session" ? who.user : error(401, "signed out");
}

export function hub(env: Env, device: string) {
  return env.DEVICE_HUB.get(env.DEVICE_HUB.idFromName(device));
}

async function ownedDevice(env: Env, userId: string, device: string): Promise<DeviceRow | null> {
  return env.DB.prepare("SELECT id, user_id, name, hostname, created_at FROM devices WHERE id = ? AND user_id = ?")
    .bind(device, userId)
    .first<DeviceRow>();
}

export async function deviceByToken(env: Env, token: string): Promise<(DeviceRow & { token_hash: string }) | null> {
  if (!token.startsWith("odt_")) return null;
  return env.DB.prepare("SELECT id, user_id, name, hostname, created_at, token_hash FROM devices WHERE token_hash = ?")
    .bind(await hashToken(token))
    .first<DeviceRow & { token_hash: string }>();
}

function text(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return trimmed.length > 0 && trimmed.length <= MaxNameLength ? trimmed : null;
}

/** POST /v2/devices — `{name, hostname?}` → `{device_token, device:{id,name}}`. */
export async function registerDevice(request: Request, env: Env): Promise<Response> {
  const user = await accountOf(request, env);
  if (user instanceof Response) return user;
  let body: Record<string, unknown>;
  try {
    body = await readJsonObject(request);
  } catch (e) {
    return error(400, (e as BadRequest).message);
  }
  const name = text(body.name);
  if (!name) return error(400, "a device name is required");
  const hostname = body.hostname === undefined || body.hostname === null ? null : text(body.hostname);
  const count = await env.DB.prepare("SELECT COUNT(*) AS n FROM devices WHERE user_id = ?")
    .bind(user.user_id)
    .first<{ n: number }>();
  if ((count?.n ?? 0) >= MaxDevicesPerAccount) {
    return error(409, `an account can have at most ${MaxDevicesPerAccount} devices; remove one first`);
  }
  const id = newDeviceId();
  const token = newToken("odt_");
  await env.DB.prepare(
    "INSERT INTO devices (id, user_id, token_hash, name, hostname, created_at) VALUES (?, ?, ?, ?, ?, ?)",
  )
    .bind(id, user.user_id, await hashToken(token), name, hostname, Date.now())
    .run();
  return json({ device_token: token, device: { id, name } }, 201);
}

/** GET /v2/devices — the account's devices, each with whether its host is connected now. */
export async function listDevices(request: Request, env: Env): Promise<Response> {
  const user = await accountOf(request, env);
  if (user instanceof Response) return user;
  const { results } = await env.DB.prepare(
    "SELECT id, user_id, name, hostname, created_at FROM devices WHERE user_id = ? ORDER BY created_at",
  )
    .bind(user.user_id)
    .all<DeviceRow>();
  const devices = await Promise.all(
    results.map(async (row) => {
      const online = await hub(env, row.id)
        .online()
        .catch(() => false);
      return {
        id: row.id,
        name: row.name,
        ...(row.hostname ? { hostname: row.hostname } : {}),
        online,
        created_at: new Date(row.created_at).toISOString(),
      };
    }),
  );
  return json({ devices });
}

/**
 * DELETE /v2/devices/<id> — by the owning account, or by the device's own
 * `odt_` token (the desktop turning its remote access off). The host's
 * control connection receives `fail` and every stream closes.
 */
export async function deleteDevice(request: Request, env: Env, device: string): Promise<Response> {
  const token = bearer(request);
  if (!token) return error(401, "signed out");
  let row: DeviceRow | null;
  if (token.startsWith("odt_")) {
    const own = await deviceByToken(env, token);
    // Already revoked (from a browser, say) reads as already gone.
    if (!own) return error(404, "no such device");
    row = own.id === device ? own : null;
  } else {
    const user = await accountOf(request, env);
    if (user instanceof Response) return user;
    row = await ownedDevice(env, user.user_id, device);
  }
  if (!row) return error(404, "no such device");
  await env.DB.prepare("DELETE FROM devices WHERE id = ?").bind(row.id).run();
  await hub(env, row.id)
    .revoke("Remote access for this computer was turned off.")
    .catch(() => undefined);
  return noContent();
}

/** POST /v2/devices/<id>/connect-ticket — `{ticket, expires_in}`, good for one WebSocket upgrade. */
export async function connectTicket(request: Request, env: Env, device: string): Promise<Response> {
  const user = await accountOf(request, env);
  if (user instanceof Response) return user;
  if (!(await ownedDevice(env, user.user_id, device))) return error(404, "no such device");
  const ticket = newToken("wst_");
  const now = Date.now();
  await env.DB.batch([
    env.DB.prepare("DELETE FROM connect_tickets WHERE expires_at <= ?").bind(now),
    env.DB.prepare(
      "INSERT INTO connect_tickets (ticket_hash, device_id, user_id, expires_at) VALUES (?, ?, ?, ?)",
    ).bind(await hashToken(ticket), device, user.user_id, now + TicketTtlSeconds * 1000),
  ]);
  return json({ ticket, expires_in: TicketTtlSeconds });
}

/** GET /v2/devices/<id>/ws?ticket= — a client socket, spliced to the host by the device's hub. */
export async function clientSocket(request: Request, env: Env, device: string): Promise<Response> {
  if (!isWebSocketUpgrade(request)) return error(426, "expected a WebSocket upgrade");
  const origin = request.headers.get("Origin");
  if (origin !== null && origin !== new URL(request.url).origin) return error(403, "cross-origin WebSocket");
  const ticket = new URL(request.url).searchParams.get("ticket") ?? "";
  if (!ticket.startsWith("wst_")) return error(401, "a connect ticket is required");
  // Spent by this lookup whatever happens next: a ticket opens one socket at most.
  const spent = await env.DB.prepare(
    "DELETE FROM connect_tickets WHERE ticket_hash = ? RETURNING device_id, user_id, expires_at",
  )
    .bind(await hashToken(ticket))
    .first<{ device_id: string; user_id: string; expires_at: number }>();
  if (!spent || spent.expires_at <= Date.now() || spent.device_id !== device) {
    return error(401, "the connect ticket is invalid or spent");
  }
  if (!(await ownedDevice(env, spent.user_id, device))) return error(404, "no such device");
  return hub(env, device).fetch(internal(request, "client", { device }));
}

/**
 * GET /v1/tunnel — the host's control socket. Its `odt_` token arrives in the
 * `Authorization` header so the relay can route the socket to the device's
 * hub before the first frame; the `register` frame repeats it.
 */
export async function controlSocket(request: Request, env: Env): Promise<Response> {
  if (!isWebSocketUpgrade(request)) return error(426, "expected a WebSocket upgrade");
  const token = bearer(request);
  const row = token ? await deviceByToken(env, token) : null;
  if (!row) {
    return refuse(
      token
        ? "This computer's remote access was revoked. Turn it on again in Settings."
        : "This relay needs the device token in the Authorization header. Update Earthshine.",
    );
  }
  return hub(env, row.id).fetch(
    internal(request, "control", {
      device: row.id,
      user: row.user_id,
      "token-hash": row.token_hash,
      name: encodeURIComponent(row.name),
    }),
  );
}

/** GET /v1/tunnel/<stream> — the host's data socket for one announced stream. */
export async function dataSocket(request: Request, env: Env, stream: string): Promise<Response> {
  if (!isWebSocketUpgrade(request)) return error(426, "expected a WebSocket upgrade");
  const dot = stream.indexOf(".");
  if (dot <= 0) return error(404, "no such stream");
  return hub(env, stream.slice(0, dot)).fetch(internal(request, "data", { stream }));
}

/** Accept the socket only to send a terminal `fail`, so the host stops retrying. */
function refuse(message: string): Response {
  const [client, server] = Object.values(new WebSocketPair()) as [WebSocket, WebSocket];
  server.accept();
  server.send(JSON.stringify({ type: "fail", message }));
  server.close(1008, "registration refused");
  return new Response(null, { status: 101, webSocket: client });
}

/** The request a hub sees: the upgrade plus `x-relay-*` facts only the Worker can vouch for. */
function internal(request: Request, kind: string, facts: Record<string, string>): Request {
  const headers = new Headers();
  for (const name of ["Upgrade", "Connection", "Sec-WebSocket-Key", "Sec-WebSocket-Version", "Sec-WebSocket-Extensions"]) {
    const value = request.headers.get(name);
    if (value !== null) headers.set(name, value);
  }
  headers.set("x-relay-kind", kind);
  for (const [key, value] of Object.entries(facts)) headers.set(`x-relay-${key}`, value);
  return new Request("https://hub.internal/", { headers });
}
