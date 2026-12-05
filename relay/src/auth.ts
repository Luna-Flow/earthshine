// Accounts: GitHub OAuth, `ts_` sessions, the PKCE account sign-in and the
// browser cookie session (docs/remote-protocol.md, "Authentication").

import { constantTimeEqual, hashToken, newToken, pkceChallenge, seal, unseal } from "./crypto";
import type { Env } from "./env";
import {
  BadRequest,
  clearCookie,
  cookies,
  error,
  json,
  noContent,
  page,
  readJsonObject,
  redirect,
  sameOrigin,
  setCookie,
} from "./http";

export const SessionCookie = "__Host-es_session";
const OAuthCookiePrefix = "__Host-es_oauth_";

const SessionTtlMs = 365 * 24 * 3600 * 1000;
const OAuthTtlMs = 10 * 60 * 1000;
const CodeTtlMs = 2 * 60 * 1000;

export interface User {
  user_id: string;
  login: string;
  avatar_url: string;
}

export type Identity =
  | { kind: "none" }
  | { kind: "invalid" }
  | { kind: "session"; user: User; token: string; tokenHash: string; via: "bearer" | "cookie" };

/** The token of an `Authorization: Bearer` header; undefined without one, null when malformed. */
export function bearer(request: Request): string | null | undefined {
  const header = request.headers.get("Authorization");
  if (header === null) return undefined;
  const match = /^Bearer\s+(\S+)\s*$/i.exec(header);
  return match ? match[1]! : null;
}

async function sessionUser(env: Env, token: string): Promise<{ user: User; tokenHash: string } | null> {
  if (!token.startsWith("ts_")) return null;
  const tokenHash = await hashToken(token);
  const row = await env.DB.prepare(
    `SELECT u.id, u.login, u.avatar_url FROM sessions s JOIN users u ON u.id = s.user_id
     WHERE s.token_hash = ? AND s.expires_at > ?`,
  )
    .bind(tokenHash, Date.now())
    .first<{ id: string; login: string; avatar_url: string }>();
  if (!row) return null;
  return { user: { user_id: row.id, login: row.login, avatar_url: row.avatar_url }, tokenHash };
}

/**
 * Who sent this request. An explicit Bearer always wins: an invalid one is
 * `invalid` and never falls back to the cookie. The cookie is consulted only
 * where `allowCookie` says so (the browser's own account routes).
 */
export async function identify(request: Request, env: Env, allowCookie: boolean): Promise<Identity> {
  const token = bearer(request);
  if (token !== undefined) {
    if (token === null) return { kind: "invalid" };
    const found = await sessionUser(env, token);
    return found ? { kind: "session", ...found, token, via: "bearer" } : { kind: "invalid" };
  }
  if (!allowCookie) return { kind: "none" };
  const cookie = cookies(request).get(SessionCookie);
  if (!cookie) return { kind: "none" };
  const found = await sessionUser(env, cookie);
  return found ? { kind: "session", ...found, token: cookie, via: "cookie" } : { kind: "none" };
}

async function createSession(env: Env, userId: string): Promise<string> {
  const token = newToken("ts_");
  const now = Date.now();
  await env.DB.batch([
    env.DB.prepare("DELETE FROM sessions WHERE expires_at <= ?").bind(now),
    env.DB.prepare("INSERT INTO sessions (token_hash, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)").bind(
      await hashToken(token),
      userId,
      now,
      now + SessionTtlMs,
    ),
  ]);
  return token;
}

async function userById(env: Env, userId: string): Promise<User | null> {
  const row = await env.DB.prepare("SELECT id, login, avatar_url FROM users WHERE id = ?")
    .bind(userId)
    .first<{ id: string; login: string; avatar_url: string }>();
  return row ? { user_id: row.id, login: row.login, avatar_url: row.avatar_url } : null;
}

// ---------------------------------------------------------------------------
// OAuth state

/** Where a GitHub round trip returns. Sealed into GitHub's `state`; the relay keeps no row for it. */
type Flow =
  | { k: "account"; s: string; c: string; p?: number; sc?: string; n: string; e: number }
  | { k: "browser"; r: string; n: string; e: number };

function oauthConfigured(env: Env): boolean {
  return Boolean(env.GITHUB_CLIENT_ID && env.GITHUB_CLIENT_SECRET && env.SESSION_SECRET);
}

function callbackUrl(env: Env): string {
  return `${env.PUBLIC_ORIGIN.replace(/\/+$/, "")}/v1/auth/callback`;
}

/** Send the browser to GitHub with explicit account selection; a cookie binds the round trip to this browser. */
async function toGitHub(env: Env, flow: Flow): Promise<Response> {
  const state = await seal(env.SESSION_SECRET!, flow);
  const url = new URL("https://github.com/login/oauth/authorize");
  url.searchParams.set("client_id", env.GITHUB_CLIENT_ID!);
  url.searchParams.set("redirect_uri", callbackUrl(env));
  url.searchParams.set("scope", "read:user");
  url.searchParams.set("state", state);
  url.searchParams.set("prompt", "select_account");
  url.searchParams.set("allow_signup", "true");
  return redirect(url.toString(), {
    "Set-Cookie": setCookie(OAuthCookiePrefix + flow.n, "1", OAuthTtlMs / 1000),
  });
}

function appSchemes(env: Env): string[] {
  return (env.APP_RETURN_SCHEMES ?? "")
    .split(",")
    .map((s) => s.trim())
    .filter(Boolean);
}

/** A same-origin path to return to after browser sign-in; anything else becomes `/`. */
export function safeReturnTo(raw: string | null): string {
  if (!raw || !raw.startsWith("/") || raw.startsWith("//") || raw.startsWith("/\\")) return "/";
  if (/[\u0000-\u001f\u007f]/.test(raw)) return "/";
  return raw;
}

/** GET /v2/auth/account/start — the native clients' PKCE sign-in. */
export async function accountStart(request: Request, env: Env): Promise<Response> {
  if (!oauthConfigured(env)) return page(503, "Sign-in unavailable", "This relay has no GitHub OAuth App configured.");
  const q = new URL(request.url).searchParams;
  const state = q.get("state") ?? "";
  const challenge = q.get("code_challenge") ?? "";
  if (!/^[A-Za-z0-9._~-]{8,128}$/.test(state)) return page(400, "Sign-in failed", "The sign-in request has no valid state.");
  if (!/^[A-Za-z0-9_-]{43}$/.test(challenge)) return page(400, "Sign-in failed", "The sign-in request has no valid code challenge.");
  if (q.get("code_challenge_method") !== "S256") return page(400, "Sign-in failed", "Only S256 code challenges are accepted.");
  const flow: Flow = { k: "account", s: state, c: challenge, n: newToken("", 16), e: Date.now() + OAuthTtlMs };
  const port = q.get("port");
  const scheme = q.get("scheme");
  if (port !== null) {
    const number = Number(port);
    if (!/^\d{1,5}$/.test(port) || number < 1 || number > 65535) {
      return page(400, "Sign-in failed", "The sign-in request names an invalid port.");
    }
    flow.p = number;
  } else if (scheme !== null && appSchemes(env).includes(scheme)) {
    flow.sc = scheme;
  } else {
    return page(400, "Sign-in failed", "The sign-in request names no return address this relay accepts.");
  }
  return toGitHub(env, flow);
}

/** GET /v2/auth/login (and /v2/auth/github) — browser sign-in that ends with the session cookie. */
export async function browserLogin(request: Request, env: Env): Promise<Response> {
  if (!oauthConfigured(env)) return page(503, "Sign-in unavailable", "This relay has no GitHub OAuth App configured.");
  const returnTo = safeReturnTo(new URL(request.url).searchParams.get("return_to"));
  return toGitHub(env, { k: "browser", r: returnTo, n: newToken("", 16), e: Date.now() + OAuthTtlMs });
}

function accountReturn(flow: Extract<Flow, { k: "account" }>, params: Record<string, string>): string {
  const query = new URLSearchParams({ ...params, state: flow.s }).toString();
  return flow.p !== undefined ? `http://127.0.0.1:${flow.p}/cb?${query}` : `${flow.sc}://oauth/complete?${query}`;
}

interface GitHubUser {
  id: number;
  login: string;
  avatar_url: string;
}

async function githubUser(env: Env, code: string): Promise<GitHubUser> {
  const tokenResponse = await fetch("https://github.com/login/oauth/access_token", {
    method: "POST",
    headers: { Accept: "application/json", "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: env.GITHUB_CLIENT_ID!,
      client_secret: env.GITHUB_CLIENT_SECRET!,
      code,
      redirect_uri: callbackUrl(env),
    }).toString(),
  });
  const grant = (await tokenResponse.json().catch(() => null)) as { access_token?: string } | null;
  if (!tokenResponse.ok || !grant?.access_token) throw new Error("GitHub did not grant an access token");
  const userResponse = await fetch("https://api.github.com/user", {
    headers: {
      Authorization: `Bearer ${grant.access_token}`,
      Accept: "application/vnd.github+json",
      "User-Agent": "earthshine-relay",
    },
  });
  const user = (await userResponse.json().catch(() => null)) as Partial<GitHubUser> | null;
  if (!userResponse.ok || typeof user?.id !== "number" || typeof user.login !== "string") {
    throw new Error("GitHub did not return the user");
  }
  return { id: user.id, login: user.login, avatar_url: typeof user.avatar_url === "string" ? user.avatar_url : "" };
}

function loginAllowed(env: Env, login: string): boolean {
  const allowed = (env.ALLOWED_GITHUB_LOGINS ?? "")
    .split(",")
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);
  return allowed.length === 0 || allowed.includes(login.toLowerCase());
}

async function upsertUser(env: Env, gh: GitHubUser): Promise<string> {
  const now = Date.now();
  const row = await env.DB.prepare(
    `INSERT INTO users (id, github_id, login, avatar_url, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)
     ON CONFLICT(github_id) DO UPDATE SET login = excluded.login, avatar_url = excluded.avatar_url,
       updated_at = excluded.updated_at
     RETURNING id`,
  )
    .bind(newToken("u_", 12), gh.id, gh.login, gh.avatar_url, now, now)
    .first<{ id: string }>();
  return row!.id;
}

/** GET /v1/auth/callback — GitHub's redirect for both flows. */
export async function oauthCallback(request: Request, env: Env): Promise<Response> {
  if (!oauthConfigured(env)) return page(503, "Sign-in unavailable", "This relay has no GitHub OAuth App configured.");
  const q = new URL(request.url).searchParams;
  const flow = await unseal<Flow>(env.SESSION_SECRET!, q.get("state") ?? "");
  if (!flow || typeof flow.e !== "number" || flow.e < Date.now()) {
    return page(400, "Sign-in expired", "This sign-in link expired or was not issued here. Start again from Earthshine.");
  }
  const bindingCookie = OAuthCookiePrefix + flow.n;
  if (cookies(request).get(bindingCookie) !== "1") {
    return page(400, "Sign-in failed", "This sign-in was started in another browser. Start again from Earthshine.");
  }
  const clear = { "Set-Cookie": clearCookie(bindingCookie) };
  const code = q.get("code");
  if (q.get("error") !== null || !code) {
    return flow.k === "account"
      ? redirect(accountReturn(flow, { error: "access_denied" }), clear)
      : redirect(flow.r, clear);
  }
  let gh: GitHubUser;
  try {
    gh = await githubUser(env, code);
  } catch {
    return page(502, "Sign-in failed", "GitHub could not confirm the sign-in. Please try again.", clear);
  }
  if (!loginAllowed(env, gh.login)) {
    return flow.k === "account"
      ? redirect(accountReturn(flow, { error: "access_denied" }), clear)
      : page(403, "Not admitted", `The GitHub account ${gh.login} is not admitted to this relay.`, clear);
  }
  const userId = await upsertUser(env, gh);
  if (flow.k === "account") {
    const code = newToken("ac_");
    const now = Date.now();
    await env.DB.batch([
      env.DB.prepare("DELETE FROM auth_codes WHERE expires_at <= ?").bind(now),
      env.DB.prepare("INSERT INTO auth_codes (code_hash, user_id, code_challenge, expires_at) VALUES (?, ?, ?, ?)").bind(
        await hashToken(code),
        userId,
        flow.c,
        now + CodeTtlMs,
      ),
    ]);
    return redirect(accountReturn(flow, { code }), clear);
  }
  const token = await createSession(env, userId);
  const headers = new Headers({ Location: flow.r, "Cache-Control": "no-store" });
  headers.append("Set-Cookie", clear["Set-Cookie"]);
  headers.append("Set-Cookie", setCookie(SessionCookie, token, SessionTtlMs / 1000));
  return new Response(null, { status: 302, headers });
}

/** POST /v2/auth/account/exchange — `{code, code_verifier}` → `{token, user}`. The code is spent either way. */
export async function accountExchange(request: Request, env: Env): Promise<Response> {
  let body: Record<string, unknown>;
  try {
    body = await readJsonObject(request);
  } catch (e) {
    return error(400, (e as BadRequest).message);
  }
  const { code, code_verifier: verifier } = body;
  if (typeof code !== "string" || typeof verifier !== "string" || !code.startsWith("ac_")) {
    return error(400, "invalid_request");
  }
  const row = await env.DB.prepare(
    "DELETE FROM auth_codes WHERE code_hash = ? RETURNING user_id, code_challenge, expires_at",
  )
    .bind(await hashToken(code))
    .first<{ user_id: string; code_challenge: string; expires_at: number }>();
  if (!row || row.expires_at <= Date.now()) return error(400, "invalid_grant");
  if (!/^[A-Za-z0-9._~-]{43,128}$/.test(verifier) || !constantTimeEqual(await pkceChallenge(verifier), row.code_challenge)) {
    return error(400, "invalid_grant");
  }
  const user = await userById(env, row.user_id);
  if (!user) return error(400, "invalid_grant");
  return json({ token: await createSession(env, row.user_id), user });
}

/** GET /v2/auth/me */
export async function me(request: Request, env: Env): Promise<Response> {
  const who = await identify(request, env, true);
  if (who.kind !== "session") return error(401, "signed out");
  return json(who.user);
}

/** POST /v2/auth/session — the browser's cookie session as a Bearer credential, same-origin only. */
export async function browserSession(request: Request, env: Env): Promise<Response> {
  if (!sameOrigin(request)) return error(403, "cross-origin request");
  const who = await identify(request, env, true);
  if (who.kind !== "session") return error(401, "signed out");
  return json({ token: who.token, user: who.user });
}

/** POST /v2/auth/logout — retires the presented session (Bearer first, else the cookie). */
export async function logout(request: Request, env: Env): Promise<Response> {
  const who = await identify(request, env, true);
  if (who.kind === "invalid") return error(401, "signed out");
  if (who.kind === "none") return noContent({ "Set-Cookie": clearCookie(SessionCookie) });
  if (who.via === "cookie" && !sameOrigin(request)) return error(403, "cross-origin request");
  await env.DB.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(who.tokenHash).run();
  // A browser's Bearer is its cookie session's own token: retire the cookie with it.
  const cookieIsThisSession = cookies(request).get(SessionCookie) === who.token;
  return noContent(cookieIsThisSession ? { "Set-Cookie": clearCookie(SessionCookie) } : {});
}
