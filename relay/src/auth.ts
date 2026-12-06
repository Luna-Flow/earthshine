// Accounts: GitHub OAuth, `ts_` sessions, the PKCE account sign-in and the
// browser cookie session (docs/remote-protocol.md, "Authentication").

import { constantTimeEqual, hashToken, newToken, pkceChallenge } from "./crypto";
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
/** A sign-in may take a while: sign-up waits for a mailed code. */
const FlowTtlMs = 30 * 60 * 1000;
/** A GitHub identity awaiting an e-mail address. */
const PendingTtlMs = 30 * 60 * 1000;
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
// Sign-in flows

/**
 * A sign-in in progress: where it ends. Stored in D1 (`oauth_flows`) under
 * the hash of an `af_` flow id that the relay's sign-in page carries, and
 * spent by whichever sign-in method finishes first.
 *
 * The account flow (Desktop, Android, iOS) carries no cookie: PKCE and the
 * client's own state protect it, and its system browser may differ from the
 * one that finishes the round trip. The browser flow ends in a session
 * cookie, so a short-lived cookie binds it to the browser that started it.
 */
export type Flow =
  | { kind: "account"; state: string; challenge: string; port?: number; scheme?: string }
  | { kind: "browser"; returnTo: string; nonce: string };

export interface StoredFlow {
  flow: Flow;
  /** The `oauth_flows` key: the hash of the `af_` flow id. */
  hash: string;
}

function oauthConfigured(env: Env): boolean {
  return Boolean(env.GITHUB_CLIENT_ID && env.GITHUB_CLIENT_SECRET);
}

export function emailConfigured(env: Env): boolean {
  return Boolean(env.PASSWORD_PEPPER && env.RESEND_API_KEY && env.MAIL_FROM);
}

function callbackUrl(env: Env): string {
  return `${env.PUBLIC_ORIGIN.replace(/\/+$/, "")}/v1/auth/callback`;
}

/** Store the flow and send the browser to the relay's sign-in page. */
async function toSignInPage(env: Env, flow: Flow): Promise<Response> {
  const id = newToken("af_");
  const now = Date.now();
  await env.DB.batch([
    env.DB.prepare("DELETE FROM oauth_flows WHERE expires_at <= ?").bind(now),
    env.DB.prepare("DELETE FROM github_pending WHERE expires_at <= ?").bind(now),
    env.DB.prepare(
      `INSERT INTO oauth_flows (state_hash, kind, client_state, code_challenge, port, scheme, return_to, browser_nonce, expires_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).bind(
      await hashToken(id),
      flow.kind,
      flow.kind === "account" ? flow.state : null,
      flow.kind === "account" ? flow.challenge : null,
      flow.kind === "account" ? (flow.port ?? null) : null,
      flow.kind === "account" ? (flow.scheme ?? null) : null,
      flow.kind === "browser" ? flow.returnTo : null,
      flow.kind === "browser" ? flow.nonce : null,
      now + FlowTtlMs,
    ),
  ]);
  return redirect(
    `/v2/auth/signin?flow=${encodeURIComponent(id)}`,
    flow.kind === "browser" ? { "Set-Cookie": setCookie(OAuthCookiePrefix + flow.nonce, "1", FlowTtlMs / 1000) } : {},
  );
}

interface FlowRow {
  state_hash: string;
  kind: string;
  client_state: string | null;
  code_challenge: string | null;
  port: number | null;
  scheme: string | null;
  return_to: string | null;
  browser_nonce: string | null;
  expires_at: number;
}

const flowColumns = "state_hash, kind, client_state, code_challenge, port, scheme, return_to, browser_nonce, expires_at";

function parseFlow(row: FlowRow | null): Flow | null {
  if (!row || row.expires_at <= Date.now()) return null;
  if (row.kind === "account" && row.client_state && row.code_challenge && (row.port !== null || row.scheme)) {
    return {
      kind: "account",
      state: row.client_state,
      challenge: row.code_challenge,
      ...(row.port !== null ? { port: row.port } : { scheme: row.scheme! }),
    };
  }
  if (row.kind === "browser" && row.return_to && row.browser_nonce) {
    return { kind: "browser", returnTo: row.return_to, nonce: row.browser_nonce };
  }
  return null;
}

/** A browser flow belongs to the browser holding its binding cookie; an account flow to whoever holds its id. */
function heldBy(request: Request, flow: Flow): boolean {
  return flow.kind === "account" || cookies(request).get(OAuthCookiePrefix + flow.nonce) === "1";
}

/** The live flow stored under `hash`, if this request's browser may finish it. */
export async function flowByHash(request: Request, env: Env, hash: string): Promise<StoredFlow | null> {
  const row = await env.DB.prepare(`SELECT ${flowColumns} FROM oauth_flows WHERE state_hash = ?`)
    .bind(hash)
    .first<FlowRow>();
  const flow = parseFlow(row);
  return flow && heldBy(request, flow) ? { flow, hash } : null;
}

/** The live flow named by an `af_` flow id, if this request's browser may finish it. */
export async function flowById(request: Request, env: Env, id: unknown): Promise<StoredFlow | null> {
  if (typeof id !== "string" || !/^af_[A-Za-z0-9_-]{43}$/.test(id)) return null;
  return flowByHash(request, env, await hashToken(id));
}

/** Where a finished flow sends the browser, and the cookies to set on the way. */
export interface Finish {
  location: string;
  cookies: string[];
}

/**
 * Spend the flow and sign `userId` in: an `ac_` code for the account flow, a
 * session cookie for the browser flow. Null when another request spent the
 * flow first.
 */
export async function finishFlow(env: Env, stored: StoredFlow, userId: string): Promise<Finish | null> {
  const spent = await env.DB.prepare("DELETE FROM oauth_flows WHERE state_hash = ? RETURNING state_hash")
    .bind(stored.hash)
    .first();
  if (!spent) return null;
  await env.DB.prepare("DELETE FROM github_pending WHERE flow_hash = ?").bind(stored.hash).run();
  const flow = stored.flow;
  if (flow.kind === "account") {
    const code = newToken("ac_");
    const now = Date.now();
    await env.DB.batch([
      env.DB.prepare("DELETE FROM auth_codes WHERE expires_at <= ?").bind(now),
      env.DB.prepare("INSERT INTO auth_codes (code_hash, user_id, code_challenge, expires_at) VALUES (?, ?, ?, ?)").bind(
        await hashToken(code),
        userId,
        flow.challenge,
        now + CodeTtlMs,
      ),
    ]);
    return { location: accountReturn(flow, { code }), cookies: [] };
  }
  const token = await createSession(env, userId);
  return {
    location: flow.returnTo,
    cookies: [clearCookie(OAuthCookiePrefix + flow.nonce), setCookie(SessionCookie, token, SessionTtlMs / 1000)],
  };
}

function finishHeaders(finish: Finish): Headers {
  const headers = new Headers({ "Cache-Control": "no-store" });
  for (const cookie of finish.cookies) headers.append("Set-Cookie", cookie);
  return headers;
}

/** The sign-in page's answer to a finished flow: `{redirect}`, which the page navigates to. */
export function finishJson(finish: Finish): Response {
  const headers = finishHeaders(finish);
  headers.set("Content-Type", "application/json; charset=utf-8");
  return new Response(JSON.stringify({ redirect: finish.location }), { status: 200, headers });
}

function finishRedirect(finish: Finish): Response {
  const headers = finishHeaders(finish);
  headers.set("Location", finish.location);
  return new Response(null, { status: 302, headers });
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

function signInUnavailable(env: Env): Response | null {
  return oauthConfigured(env) || emailConfigured(env)
    ? null
    : page(503, "Sign-in unavailable", "This relay has no sign-in method configured.");
}

/** GET /v2/auth/account/start — the native clients' PKCE sign-in, through the relay's sign-in page. */
export async function accountStart(request: Request, env: Env): Promise<Response> {
  const unavailable = signInUnavailable(env);
  if (unavailable) return unavailable;
  const q = new URL(request.url).searchParams;
  const state = q.get("state") ?? "";
  const challenge = q.get("code_challenge") ?? "";
  if (!/^[A-Za-z0-9._~-]{8,128}$/.test(state)) return page(400, "Sign-in failed", "The sign-in request has no valid state.");
  if (!/^[A-Za-z0-9_-]{43}$/.test(challenge)) return page(400, "Sign-in failed", "The sign-in request has no valid code challenge.");
  if (q.get("code_challenge_method") !== "S256") return page(400, "Sign-in failed", "Only S256 code challenges are accepted.");
  const flow: Flow = { kind: "account", state, challenge };
  const port = q.get("port");
  const scheme = q.get("scheme");
  if (port !== null) {
    const number = Number(port);
    if (!/^\d{1,5}$/.test(port) || number < 1 || number > 65535) {
      return page(400, "Sign-in failed", "The sign-in request names an invalid port.");
    }
    flow.port = number;
  } else if (scheme !== null && appSchemes(env).includes(scheme)) {
    flow.scheme = scheme;
  } else {
    return page(400, "Sign-in failed", "The sign-in request names no return address this relay accepts.");
  }
  return toSignInPage(env, flow);
}

/** GET /v2/auth/login (and /v2/auth/github) — browser sign-in that ends with the session cookie. */
export async function browserLogin(request: Request, env: Env): Promise<Response> {
  const unavailable = signInUnavailable(env);
  if (unavailable) return unavailable;
  const returnTo = safeReturnTo(new URL(request.url).searchParams.get("return_to"));
  // iOS opens `/v2/auth/github?return_to=/v2/auth/account/start?…`: the
  // account flow runs the sign-in page itself, so go there directly rather
  // than signing in twice.
  if (new URL(returnTo, "https://relay.invalid").pathname === "/v2/auth/account/start") return redirect(returnTo);
  return toSignInPage(env, { kind: "browser", returnTo, nonce: newToken("", 16) });
}

function accountReturn(flow: Extract<Flow, { kind: "account" }>, params: Record<string, string>): string {
  const query = new URLSearchParams({ ...params, state: flow.state }).toString();
  return flow.port !== undefined ? `http://127.0.0.1:${flow.port}/cb?${query}` : `${flow.scheme}://oauth/complete?${query}`;
}

const flowExpired = () =>
  page(400, "Sign-in expired", "This sign-in link expired, was already used or was started in another browser. Start again from Earthshine.");

/** GET /v2/auth/signin/github?flow=af_… — the sign-in page's "Continue with GitHub". */
export async function githubStart(request: Request, env: Env): Promise<Response> {
  if (!oauthConfigured(env)) return page(503, "Sign-in unavailable", "This relay has no GitHub OAuth App configured.");
  const stored = await flowById(request, env, new URL(request.url).searchParams.get("flow"));
  if (!stored) return flowExpired();
  const state = newToken("os_");
  await env.DB.prepare("UPDATE oauth_flows SET github_state_hash = ? WHERE state_hash = ?")
    .bind(await hashToken(state), stored.hash)
    .run();
  const url = new URL("https://github.com/login/oauth/authorize");
  url.searchParams.set("client_id", env.GITHUB_CLIENT_ID!);
  url.searchParams.set("redirect_uri", callbackUrl(env));
  url.searchParams.set("scope", "read:user");
  url.searchParams.set("state", state);
  url.searchParams.set("prompt", "select_account");
  url.searchParams.set("allow_signup", "true");
  return redirect(url.toString());
}

/** Spend GitHub's `state`: the flow that started the round trip, once, if it has not expired. */
async function takeGitHubState(request: Request, env: Env, state: string): Promise<StoredFlow | "elsewhere" | null> {
  if (!state.startsWith("os_")) return null;
  const row = await env.DB.prepare(
    `UPDATE oauth_flows SET github_state_hash = NULL WHERE github_state_hash = ? RETURNING ${flowColumns}`,
  )
    .bind(await hashToken(state))
    .first<FlowRow>();
  const flow = parseFlow(row);
  if (!flow) return null;
  return heldBy(request, flow) ? { flow, hash: row!.state_hash } : "elsewhere";
}
export interface GitHubUser {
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

/**
 * GET /v1/auth/callback — GitHub's redirect for both flows. A GitHub account
 * linked to a user with an e-mail address signs in; any other (new, or a
 * GitHub-only account from before e-mail accounts) is held in
 * `github_pending` and the sign-in page asks it for an address to bind.
 */
export async function oauthCallback(request: Request, env: Env): Promise<Response> {
  if (!oauthConfigured(env)) return page(503, "Sign-in unavailable", "This relay has no GitHub OAuth App configured.");
  const q = new URL(request.url).searchParams;
  const stored = await takeGitHubState(request, env, q.get("state") ?? "");
  if (stored === "elsewhere") {
    return page(400, "Sign-in failed", "This sign-in was started in another browser. Start again from Earthshine.");
  }
  if (!stored) {
    return page(400, "Sign-in expired", "This sign-in link expired, was already used or was not issued here. Start again from Earthshine.");
  }
  const flow = stored.flow;
  const code = q.get("code");
  const denied = async () => {
    const finish = await abandonFlow(env, stored);
    return finish ? finishRedirect(finish) : flowExpired();
  };
  if (q.get("error") !== null || !code) return denied();
  let gh: GitHubUser;
  try {
    gh = await githubUser(env, code);
  } catch {
    return page(502, "Sign-in failed", "GitHub could not confirm the sign-in. Please try again.");
  }
  if (!loginAllowed(env, gh.login)) {
    if (flow.kind === "account") return denied();
    return page(403, "Not admitted", `The GitHub account ${gh.login} is not admitted to this relay.`);
  }
  const linked = await env.DB.prepare("SELECT id, email FROM users WHERE github_id = ?")
    .bind(gh.id)
    .first<{ id: string; email: string | null }>();
  if (linked?.email) {
    await env.DB.prepare("UPDATE users SET login = ?, avatar_url = ?, updated_at = ? WHERE id = ?")
      .bind(gh.login, gh.avatar_url, Date.now(), linked.id)
      .run();
    const finish = await finishFlow(env, stored, linked.id);
    return finish ? finishRedirect(finish) : flowExpired();
  }
  const pending = newToken("gb_");
  await env.DB.prepare(
    `INSERT INTO github_pending (token_hash, flow_hash, github_id, login, avatar_url, expires_at) VALUES (?, ?, ?, ?, ?, ?)`,
  )
    .bind(await hashToken(pending), stored.hash, gh.id, gh.login, gh.avatar_url, Date.now() + PendingTtlMs)
    .run();
  const fragment = new URLSearchParams({ bind: pending, login: gh.login }).toString();
  return redirect(`/v2/auth/signin#${fragment}`);
}

/**
 * End a flow without signing in (GitHub denied or refused the account): the
 * account flow hears `error=access_denied`; the browser returns to its page
 * still signed out.
 */
async function abandonFlow(env: Env, stored: StoredFlow): Promise<Finish | null> {
  const spent = await env.DB.prepare("DELETE FROM oauth_flows WHERE state_hash = ? RETURNING state_hash")
    .bind(stored.hash)
    .first();
  if (!spent) return null;
  const flow = stored.flow;
  return flow.kind === "account"
    ? { location: accountReturn(flow, { error: "access_denied" }), cookies: [] }
    : { location: flow.returnTo, cookies: [clearCookie(OAuthCookiePrefix + flow.nonce)] };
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
