import { SELF } from "cloudflare:test";
import { vi } from "vitest";

export const Origin = "https://relay.test";

export function relay(path: string, init: RequestInit = {}): Promise<Response> {
  return SELF.fetch(Origin + path, { redirect: "manual", ...init });
}

export function b64url(bytes: ArrayBuffer | Uint8Array): string {
  const view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  let binary = "";
  for (const byte of view) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export async function s256(verifier: string): Promise<string> {
  return b64url(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier)));
}

export interface FakeGitHubUser {
  id: number;
  login: string;
  avatar_url?: string;
}

/** Answer GitHub's token and user endpoints for `user`; every other request goes out unchanged. */
export function mockGitHub(user: FakeGitHubUser, options: { tokenOk?: boolean } = {}) {
  const original = globalThis.fetch;
  const calls: { url: string; body?: string }[] = [];
  const spy = vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const request = new Request(input as RequestInfo, init);
    const url = request.url;
    if (url === "https://github.com/login/oauth/access_token") {
      calls.push({ url, body: await request.text() });
      return options.tokenOk === false
        ? Response.json({ error: "bad_verification_code" })
        : Response.json({ access_token: "gho_test", token_type: "bearer", scope: "read:user" });
    }
    if (url === "https://api.github.com/user") {
      calls.push({ url });
      return Response.json({ avatar_url: `https://avatars.test/${user.id}`, ...user });
    }
    return original(input as RequestInfo, init);
  });
  return { calls, restore: () => spy.mockRestore() };
}

/** Follow `/v2/auth/account/start` to GitHub; returns GitHub's `os_` state. */
export async function startAccount(query: Record<string, string>) {
  const response = await relay(`/v2/auth/account/start?${new URLSearchParams(query)}`);
  return githubLeg(response);
}

/** The redirect to GitHub: its URL, GitHub's `state`, and the browser-binding cookie if one was set. */
export function githubLeg(response: Response) {
  if (response.status !== 302) throw new Error(`expected a redirect, got ${response.status}`);
  const location = new URL(response.headers.get("Location")!);
  const setCookie = response.headers.get("Set-Cookie");
  const cookie = setCookie === null ? null : setCookie.split(";")[0]!;
  return { location, state: location.searchParams.get("state")!, cookie };
}

/** The whole desktop sign-in: start, GitHub (mocked), callback, exchange. */
export async function signIn(user: FakeGitHubUser): Promise<{ token: string; user_id: string }> {
  const verifier = crypto.randomUUID().replace(/-/g, "") + crypto.randomUUID().replace(/-/g, "");
  const github = mockGitHub(user);
  try {
    const { state } = await startAccount({
      state: "clientstate1",
      code_challenge: await s256(verifier),
      code_challenge_method: "S256",
      port: "48123",
    });
    const callback = await relay(`/v1/auth/callback?code=gh-code&state=${encodeURIComponent(state)}`);
    const back = new URL(callback.headers.get("Location")!);
    const exchange = await relay("/v2/auth/account/exchange", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code: back.searchParams.get("code"), code_verifier: verifier }),
    });
    const body = (await exchange.json()) as { token: string; user: { user_id: string } };
    return { token: body.token, user_id: body.user.user_id };
  } finally {
    github.restore();
  }
}

export function bearer(token: string): Record<string, string> {
  return { Authorization: `Bearer ${token}` };
}

export async function registerDevice(token: string, name = "MacBook"): Promise<{ id: string; deviceToken: string }> {
  const response = await relay("/v2/devices", {
    method: "POST",
    headers: { ...bearer(token), "Content-Type": "application/json" },
    body: JSON.stringify({ name, hostname: name }),
  });
  if (response.status !== 201) throw new Error(`device registration answered ${response.status}`);
  const body = (await response.json()) as { device_token: string; device: { id: string } };
  return { id: body.device.id, deviceToken: body.device_token };
}

export async function ticket(token: string, device: string): Promise<Response> {
  return relay(`/v2/devices/${device}/connect-ticket`, { method: "POST", headers: bearer(token) });
}

/** A test-side WebSocket with an awaitable inbox and close. */
export class Socket {
  private inbox: string[] = [];
  private waiters: ((value: string) => void)[] = [];
  readonly closed: Promise<{ code: number; reason: string }>;
  isClosed = false;

  constructor(readonly ws: WebSocket) {
    ws.accept();
    ws.addEventListener("message", (event) => {
      const data = typeof event.data === "string" ? event.data : new TextDecoder().decode(event.data as ArrayBuffer);
      const waiter = this.waiters.shift();
      if (waiter) waiter(data);
      else this.inbox.push(data);
    });
    this.closed = new Promise((resolve) => {
      ws.addEventListener("close", (event) => {
        this.isClosed = true;
        resolve({ code: event.code, reason: event.reason });
      });
    });
  }

  next(timeoutMs = 2000): Promise<string> {
    const queued = this.inbox.shift();
    if (queued !== undefined) return Promise.resolve(queued);
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("no message arrived")), timeoutMs);
      this.waiters.push((value) => {
        clearTimeout(timer);
        resolve(value);
      });
    });
  }

  async nextJson<T = Record<string, unknown>>(): Promise<T> {
    return JSON.parse(await this.next()) as T;
  }

  send(data: string) {
    this.ws.send(data);
  }

  close(code = 1000, reason = "") {
    this.ws.close(code, reason);
  }

  waitClosed(timeoutMs = 2000): Promise<{ code: number; reason: string }> {
    return Promise.race([
      this.closed,
      new Promise<never>((_, reject) => setTimeout(() => reject(new Error("the socket stayed open")), timeoutMs)),
    ]);
  }
}

export async function upgrade(path: string, headers: Record<string, string> = {}): Promise<Socket | Response> {
  const response = await relay(path, { headers: { Upgrade: "websocket", ...headers } });
  if (response.status !== 101 || !response.webSocket) return response;
  return new Socket(response.webSocket);
}

export async function mustUpgrade(path: string, headers: Record<string, string> = {}): Promise<Socket> {
  const socket = await upgrade(path, headers);
  if (socket instanceof Response) throw new Error(`upgrade of ${path} answered ${socket.status}: ${await socket.text()}`);
  return socket;
}

/** A fake desktop host: registers its control socket and returns it with the device id. */
export async function connectHost(deviceToken: string, name = "MacBook") {
  const control = await mustUpgrade("/v1/tunnel", bearer(deviceToken));
  control.send(JSON.stringify({ type: "register", device_token: deviceToken, name }));
  const registered = await control.nextJson<{ type: string; device?: string; message?: string }>();
  return { control, registered };
}

let nextGitHubId = 1000;
export function freshUser(login = "user"): FakeGitHubUser {
  nextGitHubId += 1;
  return { id: nextGitHubId, login: `${login}${nextGitHubId}` };
}
