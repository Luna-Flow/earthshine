// Web Push: VAPID (RFC 8292) and aes128gcm payload encryption (RFC 8291),
// with WebCrypto only. The payload shape is the service worker's contract in
// desktop/pwa/README.md.

import { identify } from "./auth";
import { b64url, b64urlDecode, randomBytes, utf8 } from "./crypto";
import type { Env } from "./env";
import { BadRequest, error, json, noContent, readJsonObject } from "./http";

const MaxSubscriptionsPerAccount = 20;
const Locales = new Set(["en", "zh-Hans", "zh-Hant", "ja", "es"]);
const BannerChars = 180;

/** The `event` of a host's `notify` control frame. */
export type HostEvent =
  | { kind: "finished"; session: string; status: string; answer?: string }
  | { kind: "approval"; session: string; tool: string; detail: string };

export interface Subscription {
  endpoint: string;
  p256dh: string;
  auth: string;
}

function pushConfigured(env: Env): boolean {
  return Boolean(env.VAPID_PUBLIC_KEY && env.VAPID_PRIVATE_KEY);
}

// ---------------------------------------------------------------------------
// Encryption

async function hkdf(salt: Uint8Array, ikm: Uint8Array, info: Uint8Array, length: number): Promise<Uint8Array> {
  const key = await crypto.subtle.importKey("raw", ikm, "HKDF", false, ["deriveBits"]);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt, info }, key, length * 8));
}

function concat(...parts: Uint8Array[]): Uint8Array {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.byteLength, 0));
  let offset = 0;
  for (const part of parts) {
    out.set(part, offset);
    offset += part.byteLength;
  }
  return out;
}

/** RFC 8291 §3-4: one aes128gcm record for the subscription's keys. */
export async function encryptPayload(subscription: Subscription, plaintext: Uint8Array): Promise<Uint8Array> {
  const uaPublic = b64urlDecode(subscription.p256dh);
  const authSecret = b64urlDecode(subscription.auth);
  if (uaPublic.byteLength !== 65 || authSecret.byteLength < 16) throw new Error("malformed subscription keys");
  const ua = await crypto.subtle.importKey("raw", uaPublic, { name: "ECDH", namedCurve: "P-256" }, false, []);
  const local = (await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, [
    "deriveBits",
  ])) as CryptoKeyPair;
  const asPublic = new Uint8Array((await crypto.subtle.exportKey("raw", local.publicKey)) as ArrayBuffer);
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: "ECDH", public: ua } as unknown as SubtleCryptoDeriveKeyAlgorithm, local.privateKey, 256));
  const ikm = await hkdf(authSecret, shared, concat(utf8("WebPush: info\0"), uaPublic, asPublic), 32);
  const salt = randomBytes(16);
  const cek = await hkdf(salt, ikm, utf8("Content-Encoding: aes128gcm\0"), 16);
  const nonce = await hkdf(salt, ikm, utf8("Content-Encoding: nonce\0"), 12);
  const key = await crypto.subtle.importKey("raw", cek, "AES-GCM", false, ["encrypt"]);
  // A single record: the plaintext, then the 0x02 last-record delimiter.
  const sealed = new Uint8Array(
    await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce }, key, concat(plaintext, new Uint8Array([2]))),
  );
  const header = new Uint8Array(16 + 4 + 1 + 65);
  header.set(salt, 0);
  new DataView(header.buffer).setUint32(16, 4096);
  header[20] = 65;
  header.set(asPublic, 21);
  return concat(header, sealed);
}

/** RFC 8292: `vapid t=<ES256 JWT>, k=<public key>` for the endpoint's origin. */
export async function vapidAuthorization(env: Env, endpoint: string): Promise<string> {
  const publicKey = b64urlDecode(env.VAPID_PUBLIC_KEY!);
  if (publicKey.byteLength !== 65) throw new Error("VAPID_PUBLIC_KEY must be an uncompressed P-256 point");
  const key = await crypto.subtle.importKey(
    "jwk",
    {
      kty: "EC",
      crv: "P-256",
      d: env.VAPID_PRIVATE_KEY!,
      x: b64url(publicKey.slice(1, 33)),
      y: b64url(publicKey.slice(33, 65)),
      ext: true,
    },
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const header = b64url(utf8(JSON.stringify({ typ: "JWT", alg: "ES256" })));
  const claims = b64url(
    utf8(
      JSON.stringify({
        aud: new URL(endpoint).origin,
        exp: Math.floor(Date.now() / 1000) + 12 * 3600,
        sub: env.VAPID_SUBJECT || env.PUBLIC_ORIGIN,
      }),
    ),
  );
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, utf8(`${header}.${claims}`));
  return `vapid t=${header}.${claims}.${b64url(signature)}, k=${env.VAPID_PUBLIC_KEY}`;
}

/** Deliver one payload. Returns false when the push service says the subscription is gone. */
export async function sendPush(env: Env, subscription: Subscription, payload: unknown, urgency = "normal"): Promise<boolean> {
  const body = await encryptPayload(subscription, utf8(JSON.stringify(payload)));
  const response = await fetch(subscription.endpoint, {
    method: "POST",
    headers: {
      Authorization: await vapidAuthorization(env, subscription.endpoint),
      "Content-Encoding": "aes128gcm",
      "Content-Type": "application/octet-stream",
      TTL: String(24 * 3600),
      Urgency: urgency,
    },
    body,
  });
  return !(response.status === 404 || response.status === 410);
}

// ---------------------------------------------------------------------------
// Host events

function cut(text: string): string {
  const chars = Array.from(text);
  return chars.length > BannerChars ? chars.slice(0, BannerChars).join("") : text;
}

/** The service worker payload for a host event, or null for one this relay does not know. */
export function hostPayload(
  event: HostEvent,
  device: string,
  deviceName: string,
  locale: string,
): Record<string, unknown> | null {
  if (typeof event.session !== "string") return null;
  const url = `/device/${encodeURIComponent(device)}/chat/session/${encodeURIComponent(event.session)}`;
  const base = { v: 1, locale, url, device_name: deviceName };
  if (event.kind === "finished" && typeof event.status === "string") {
    return {
      ...base,
      kind: "finished",
      status: event.status,
      ...(typeof event.answer === "string" ? { answer: cut(event.answer) } : {}),
    };
  }
  if (event.kind === "approval" && typeof event.tool === "string" && typeof event.detail === "string") {
    return { ...base, kind: "approval", tool: cut(event.tool), detail: cut(event.detail) };
  }
  return null;
}

/** A host's `notify`: one push to each of its account's subscriptions; gone subscriptions are dropped. */
export async function notifyAccount(
  env: Env,
  target: { user: string; device: string; deviceName: string; event: HostEvent },
): Promise<void> {
  if (!pushConfigured(env)) return;
  const { results } = await env.DB.prepare(
    "SELECT endpoint, p256dh, auth, locale FROM push_subscriptions WHERE user_id = ?",
  )
    .bind(target.user)
    .all<Subscription & { locale: string }>();
  await Promise.all(
    results.map(async (subscription) => {
      const payload = hostPayload(target.event, target.device, target.deviceName, subscription.locale);
      if (!payload) return;
      const urgency = target.event.kind === "approval" ? "high" : "normal";
      const alive = await sendPush(env, subscription, payload, urgency).catch(() => true);
      if (!alive) {
        await env.DB.prepare("DELETE FROM push_subscriptions WHERE endpoint = ?").bind(subscription.endpoint).run();
      }
    }),
  );
}

// ---------------------------------------------------------------------------
// Routes

/** GET /v2/push/key — `{public_key}`, or 404 when this relay has push off. */
export function pushKey(env: Env): Response {
  return pushConfigured(env) ? json({ public_key: env.VAPID_PUBLIC_KEY }) : error(404, "push is not configured");
}

function validSubscription(body: Record<string, unknown>): Subscription | null {
  const { endpoint, keys } = body;
  if (typeof endpoint !== "string" || endpoint.length > 2048) return null;
  try {
    if (new URL(endpoint).protocol !== "https:") return null;
  } catch {
    return null;
  }
  if (!keys || typeof keys !== "object") return null;
  const { p256dh, auth } = keys as Record<string, unknown>;
  if (typeof p256dh !== "string" || typeof auth !== "string") return null;
  try {
    if (b64urlDecode(p256dh).byteLength !== 65 || b64urlDecode(auth).byteLength < 16) return null;
  } catch {
    return null;
  }
  return { endpoint, p256dh, auth };
}

async function body(request: Request): Promise<Record<string, unknown> | Response> {
  try {
    return await readJsonObject(request);
  } catch (e) {
    return error(400, (e as BadRequest).message);
  }
}

/** PUT /v2/push/subscription — `{endpoint, keys:{p256dh,auth}, locale}` for this browser session. */
export async function putSubscription(request: Request, env: Env): Promise<Response> {
  const who = await identify(request, env, false);
  if (who.kind !== "session") return error(401, "signed out");
  const parsed = await body(request);
  if (parsed instanceof Response) return parsed;
  const subscription = validSubscription(parsed);
  if (!subscription) return error(400, "malformed push subscription");
  const locale = typeof parsed.locale === "string" && Locales.has(parsed.locale) ? parsed.locale : "en";
  const count = await env.DB.prepare(
    "SELECT COUNT(*) AS n FROM push_subscriptions WHERE user_id = ? AND endpoint <> ?",
  )
    .bind(who.user.user_id, subscription.endpoint)
    .first<{ n: number }>();
  if ((count?.n ?? 0) >= MaxSubscriptionsPerAccount) return error(409, "too many devices receive notifications");
  await env.DB.prepare(
    `INSERT INTO push_subscriptions (endpoint, user_id, session_hash, p256dh, auth, locale, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?)
     ON CONFLICT(endpoint) DO UPDATE SET user_id = excluded.user_id, session_hash = excluded.session_hash,
       p256dh = excluded.p256dh, auth = excluded.auth, locale = excluded.locale`,
  )
    .bind(subscription.endpoint, who.user.user_id, who.tokenHash, subscription.p256dh, subscription.auth, locale, Date.now())
    .run();
  return noContent();
}

/** DELETE /v2/push/subscription — `{endpoint}`. */
export async function deleteSubscription(request: Request, env: Env): Promise<Response> {
  const who = await identify(request, env, false);
  if (who.kind !== "session") return error(401, "signed out");
  const parsed = await body(request);
  if (parsed instanceof Response) return parsed;
  if (typeof parsed.endpoint !== "string") return error(400, "an endpoint is required");
  await env.DB.prepare("DELETE FROM push_subscriptions WHERE endpoint = ? AND user_id = ?")
    .bind(parsed.endpoint, who.user.user_id)
    .run();
  return noContent();
}

/** POST /v2/push/test — `{endpoint}`: a test notification to that one subscription of this account. */
export async function testPush(request: Request, env: Env): Promise<Response> {
  const who = await identify(request, env, false);
  if (who.kind !== "session") return error(401, "signed out");
  if (!pushConfigured(env)) return error(404, "push is not configured");
  const parsed = await body(request);
  if (parsed instanceof Response) return parsed;
  const row = await env.DB.prepare(
    "SELECT endpoint, p256dh, auth, locale FROM push_subscriptions WHERE endpoint = ? AND user_id = ?",
  )
    .bind(typeof parsed.endpoint === "string" ? parsed.endpoint : "", who.user.user_id)
    .first<Subscription & { locale: string }>();
  if (!row) return error(404, "this device is not subscribed");
  let alive: boolean;
  try {
    alive = await sendPush(env, row, { v: 1, kind: "test", locale: row.locale, url: "/" }, "normal");
  } catch {
    return error(502, "the push service did not accept the notification");
  }
  if (!alive) {
    await env.DB.prepare("DELETE FROM push_subscriptions WHERE endpoint = ?").bind(row.endpoint).run();
    return error(410, "the push service no longer knows this device; turn notifications on again");
  }
  return noContent();
}
