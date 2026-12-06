import { SELF } from "cloudflare:test";
import { vi } from "vitest";
import { lastCode } from "./mail";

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

/** The redirect of a start route to the relay's sign-in page: the `af_` flow id and the browser-binding cookie, if any. */
export function signInLeg(response: Response) {
  if (response.status !== 302) throw new Error(`expected a redirect, got ${response.status}`);
  const location = new URL(response.headers.get("Location")!, Origin);
  if (location.pathname !== "/v2/auth/signin") throw new Error(`expected the sign-in page, got ${location}`);
  const setCookie = response.headers.get("Set-Cookie");
  const cookie = setCookie === null ? null : setCookie.split(";")[0]!;
  return { location, flow: location.searchParams.get("flow")!, cookie };
}

export const AccountQuery = {
  state: "clientstate1",
  code_challenge_method: "S256",
  port: "48123",
};

/** `/v2/auth/account/start` with `query` (plus AccountQuery defaults): the flow id. */
export async function startAccount(query: Record<string, string>) {
  const response = await relay(`/v2/auth/account/start?${new URLSearchParams({ ...AccountQuery, ...query })}`);
  return signInLeg(response);
}

/** `/v2/auth/login`: the flow id and the browser-binding cookie. */
export async function startBrowser(returnTo = "/") {
  return signInLeg(await relay(`/v2/auth/login?prompt=select_account&return_to=${encodeURIComponent(returnTo)}`));
}

/** The sign-in page's "Continue with GitHub": the redirect to GitHub and its `state`. */
export async function githubLeg(flow: string, cookie: string | null = null) {
  const response = await relay(`/v2/auth/signin/github?flow=${encodeURIComponent(flow)}`, {
    headers: cookie ? { Cookie: cookie } : {},
  });
  if (response.status !== 302) throw new Error(`expected a redirect to GitHub, got ${response.status}`);
  const location = new URL(response.headers.get("Location")!);
  return { location, state: location.searchParams.get("state")! };
}

/** A same-origin JSON POST from the sign-in page. */
export function pagePost(path: string, body: Record<string, unknown>, cookie: string | null = null, ip = "198.51.100.1") {
  return relay(path, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Origin,
      "CF-Connecting-IP": ip,
      ...(cookie ? { Cookie: cookie } : {}),
    },
    body: JSON.stringify(body),
  });
}

/** The pending GitHub binding of a callback redirect (`/v2/auth/signin#bind=gb_…&login=…`). */
export function pendingOf(callback: Response): { pending: string; login: string } {
  if (callback.status !== 302) throw new Error(`expected a redirect, got ${callback.status}`);
  const location = new URL(callback.headers.get("Location")!, Origin);
  if (location.pathname !== "/v2/auth/signin") throw new Error(`expected the binding page, got ${location}`);
  const fragment = new URLSearchParams(location.hash.slice(1));
  return { pending: fragment.get("bind")!, login: fragment.get("login")! };
}

export function exchange(code: string | null, verifier: string) {
  return relay("/v2/auth/account/exchange", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ code, code_verifier: verifier }),
  });
}

let nextIp = 1;
/** A distinct client address, so per-address limits of one test do not reach another. */
export function freshIp(): string {
  nextIp += 1;
  return `203.0.${Math.floor(nextIp / 250)}.${nextIp % 250}`;
}

/**
 * The whole desktop sign-in through GitHub: start, GitHub (mocked), callback,
 * binding the address `<login>@example.test` on first sign-in, exchange.
 */
export async function signIn(user: FakeGitHubUser): Promise<{ token: string; user_id: string }> {
  const verifier = crypto.randomUUID().replace(/-/g, "") + crypto.randomUUID().replace(/-/g, "");
  const github = mockGitHub(user);
  try {
    const { flow } = await startAccount({ code_challenge: await s256(verifier) });
    const { state } = await githubLeg(flow);
    let back = await relay(`/v1/auth/callback?code=gh-code&state=${encodeURIComponent(state)}`);
    const location = new URL(back.headers.get("Location")!, Origin);
    if (location.pathname === "/v2/auth/signin") {
      const { pending } = pendingOf(back);
      const email = `${user.login}@example.test`.toLowerCase();
      const ip = freshIp();
      const sent = await pagePost("/v2/auth/email/code", { pending, email, purpose: "bind" }, null, ip);
      if (sent.status !== 200) throw new Error(`bind code answered ${sent.status}: ${await sent.text()}`);
      const bound = await pagePost("/v2/auth/github/bind", { pending, email, code: lastCode(email) }, null, ip);
      if (bound.status !== 200) throw new Error(`bind answered ${bound.status}: ${await bound.text()}`);
      back = new Response(null, { status: 302, headers: { Location: ((await bound.json()) as { redirect: string }).redirect } });
    }
    const code = new URL(back.headers.get("Location")!).searchParams.get("code");
    const response = await exchange(code, verifier);
    const body = (await response.json()) as { token: string; user: { user_id: string } };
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
