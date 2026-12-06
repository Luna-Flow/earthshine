// E-mail accounts: mailed codes, passwords, sign-up, password reset and the
// binding of an e-mail address to a GitHub sign-in. Every route here is a
// same-origin JSON POST from the relay's sign-in page, names the sign-in flow
// it belongs to, and ends that flow exactly as a GitHub sign-in would
// (relay/README.md, docs/remote-protocol.md "Authentication").

import { finishFlow, finishJson, flowByHash, flowById, type StoredFlow } from "./auth";
import { b64urlDecode, constantTimeEqual, hashToken, hmac, newToken, sixDigitCode } from "./crypto";
import type { Env } from "./env";
import { BadRequest, error, json, readJsonObject, sameOrigin } from "./http";
import {
  allowDailySend,
  allowMailRequest,
  clientAddress,
  passwordFailed,
  passwordLocked,
  passwordSucceeded,
} from "./limits";
import { alreadyRegisteredMail, type CodePurpose, codeMail, mailSender, type MailMessage } from "./mail";

const CodeTtlMs = 10 * 60 * 1000;
const CodeAttempts = 5;

/** Trimmed and lowercased; null when it does not look like an address. */
export function normalizeEmail(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const email = raw.trim().toLowerCase();
  if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return null;
  return email;
}

/** The client's Argon2id output: base64url of 32 bytes. */
function passwordShape(raw: unknown): string | null {
  return typeof raw === "string" && /^[A-Za-z0-9_-]{43}$/.test(raw) ? raw : null;
}

async function storedPassword(env: Env, clientHash: string): Promise<string> {
  return hmac(env.PASSWORD_PEPPER!, b64urlDecode(clientHash));
}

function emailAllowed(env: Env, email: string): boolean {
  const allowed = (env.ALLOWED_EMAILS ?? "")
    .split(",")
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);
  return allowed.length === 0 || allowed.includes(email);
}

async function codeHash(purpose: CodePurpose, email: string, code: string): Promise<string> {
  return hashToken(`${purpose}:${email}:${code}`);
}

/** A fresh code for `email` and `purpose`, replacing any earlier one, and when it expires. */
async function issueCode(env: Env, email: string, purpose: CodePurpose): Promise<{ code: string; expiresAt: number }> {
  const code = sixDigitCode();
  const now = Date.now();
  await env.DB.batch([
    env.DB.prepare("DELETE FROM email_codes WHERE expires_at <= ?").bind(now),
    env.DB.prepare(
      `INSERT INTO email_codes (email, purpose, code_hash, attempts, expires_at) VALUES (?, ?, ?, 0, ?)
       ON CONFLICT(email, purpose) DO UPDATE SET code_hash = excluded.code_hash, attempts = 0,
         expires_at = excluded.expires_at`,
    ).bind(email, purpose, await codeHash(purpose, email, code), now + CodeTtlMs),
  ]);
  return { code, expiresAt: now + CodeTtlMs };
}

/** Spend the live code if `code` matches it. Every try counts; the fifth wrong one ends the code. */
async function spendCode(env: Env, email: string, purpose: CodePurpose, code: unknown): Promise<boolean> {
  if (typeof code !== "string" || !/^\d{6}$/.test(code.trim())) return false;
  const row = await env.DB.prepare(
    `UPDATE email_codes SET attempts = attempts + 1
     WHERE email = ? AND purpose = ? AND expires_at > ? AND attempts < ?
     RETURNING code_hash`,
  )
    .bind(email, purpose, Date.now(), CodeAttempts)
    .first<{ code_hash: string }>();
  if (!row || !constantTimeEqual(row.code_hash, await codeHash(purpose, email, code.trim()))) return false;
  const spent = await env.DB.prepare("DELETE FROM email_codes WHERE email = ? AND purpose = ? AND code_hash = ?")
    .bind(email, purpose, row.code_hash)
    .run();
  return spent.meta.changes === 1;
}

interface UserRow {
  id: string;
  github_id: number | null;
  email: string | null;
  password_hash: string | null;
}

function userByEmail(env: Env, email: string): Promise<UserRow | null> {
  return env.DB.prepare("SELECT id, github_id, email, password_hash FROM users WHERE email = ?")
    .bind(email)
    .first<UserRow>();
}

// ---------------------------------------------------------------------------
// Request plumbing

interface Pending {
  hash: string;
  github_id: number;
  login: string;
  avatar_url: string;
}

interface Call {
  body: Record<string, unknown>;
  flow: StoredFlow;
  /** Set when the request names a GitHub identity awaiting an address (`pending: "gb_…"`). */
  pending?: Pending;
}

/** Same-origin check, body, and the flow the request names (by `flow`, or by `pending` for GitHub binding). */
async function open(request: Request, env: Env): Promise<Call | Response> {
  if (!sameOrigin(request)) return error(403, "cross_origin");
  let body: Record<string, unknown>;
  try {
    body = await readJsonObject(request);
  } catch (e) {
    return error(400, (e as BadRequest).message);
  }
  if (typeof body.pending === "string") {
    if (!/^gb_[A-Za-z0-9_-]{43}$/.test(body.pending)) return error(400, "flow_expired");
    const hash = await hashToken(body.pending);
    const row = await env.DB.prepare(
      "SELECT token_hash, flow_hash, github_id, login, avatar_url FROM github_pending WHERE token_hash = ? AND expires_at > ?",
    )
      .bind(hash, Date.now())
      .first<{ token_hash: string; flow_hash: string; github_id: number; login: string; avatar_url: string }>();
    const flow = row ? await flowByHash(request, env, row.flow_hash) : null;
    if (!row || !flow) return error(400, "flow_expired");
    return { body, flow, pending: { hash, github_id: row.github_id, login: row.login, avatar_url: row.avatar_url } };
  }
  const flow = await flowById(request, env, body.flow);
  return flow ? { body, flow } : error(400, "flow_expired");
}

async function finish(env: Env, flow: StoredFlow, userId: string): Promise<Response> {
  const done = await finishFlow(env, flow, userId);
  return done ? finishJson(done) : error(400, "flow_expired");
}

const passwordUnavailable = () => error(503, "password_unavailable");

// ---------------------------------------------------------------------------
// Routes

/**
 * POST /v2/auth/email/code — `{flow, email, purpose}` with purpose `signup`,
 * `signin` or `reset`, or `{pending, email, purpose: "bind"}`. The answer is
 * the same whether or not the address has an account: sign-up mails an
 * existing account a notice instead of a code, and sign-in or reset mails an
 * unknown address nothing.
 */
export async function sendCode(request: Request, env: Env): Promise<Response> {
  const sender = mailSender(env);
  if (!sender) return error(503, "mail_unavailable");
  const call = await open(request, env);
  if (call instanceof Response) return call;
  const purpose = call.body.purpose;
  if (purpose !== "signup" && purpose !== "signin" && purpose !== "reset" && purpose !== "bind") {
    return error(400, "invalid_request");
  }
  if ((purpose === "bind") !== (call.pending !== undefined)) return error(400, "invalid_request");
  const email = normalizeEmail(call.body.email);
  if (!email) return error(400, "invalid_email");

  const existing = await userByEmail(env, email);
  if (purpose === "signup" && !emailAllowed(env, email)) return error(403, "not_admitted");
  if (purpose === "bind" && !existing && !emailAllowed(env, email)) return error(403, "not_admitted");
  if (!(await allowMailRequest(env, email, clientAddress(request)))) return error(429, "rate_limited");

  // What to mail: a code, a notice that the address already has an account, or nothing.
  const send: "code" | "notice" | null =
    purpose === "signup" ? (existing ? "notice" : "code") : purpose === "bind" || existing ? "code" : null;
  if (send === null) return json({ ok: true });
  if (!(await allowDailySend(env))) return error(503, "daily_mail_limit");
  const origin = new URL(request.url).origin;
  let message: MailMessage;
  if (send === "notice") {
    message = alreadyRegisteredMail(email, origin);
  } else {
    const { code, expiresAt } = await issueCode(env, email, purpose);
    // Cloudflare names the asker's time zone from their address, so the mail
    // can show the expiry in their local time.
    const timeZone = (request.cf as { timezone?: string } | undefined)?.timezone;
    message = codeMail(email, purpose, code, { origin, expiresAt, timeZone });
  }
  try {
    await sender.send(message);
  } catch (e) {
    console.error("mail failed", e);
    if (send === "code") {
      await env.DB.prepare("DELETE FROM email_codes WHERE email = ? AND purpose = ?").bind(email, purpose).run();
    }
    return error(502, "mail_failed");
  }
  return json({ ok: true });
}

/** POST /v2/auth/email/signup — `{flow, email, code, password}`: a new account with a verified address. */
export async function signUp(request: Request, env: Env): Promise<Response> {
  if (!env.PASSWORD_PEPPER) return passwordUnavailable();
  const call = await open(request, env);
  if (call instanceof Response) return call;
  const email = normalizeEmail(call.body.email);
  const password = passwordShape(call.body.password);
  if (!email || !password) return error(400, "invalid_request");
  if (!emailAllowed(env, email)) return error(403, "not_admitted");
  if (!(await spendCode(env, email, "signup", call.body.code))) return error(400, "invalid_code");
  const now = Date.now();
  const created = await env.DB.prepare(
    `INSERT INTO users (id, github_id, email, password_hash, email_verified_at, login, avatar_url, created_at, updated_at)
     VALUES (?, NULL, ?, ?, ?, ?, '', ?, ?)
     ON CONFLICT(email) DO NOTHING
     RETURNING id`,
  )
    .bind(newToken("u_", 12), email, await storedPassword(env, password), now, email.split("@")[0]!, now, now)
    .first<{ id: string }>();
  if (!created) return error(409, "account_exists");
  return finish(env, call.flow, created.id);
}

/** POST /v2/auth/email/password — `{flow, email, password}`. */
export async function passwordSignIn(request: Request, env: Env): Promise<Response> {
  if (!env.PASSWORD_PEPPER) return passwordUnavailable();
  const call = await open(request, env);
  if (call instanceof Response) return call;
  const email = normalizeEmail(call.body.email);
  const password = passwordShape(call.body.password);
  if (!email || !password) return error(400, "invalid_request");
  if (await passwordLocked(env, email)) return error(429, "locked");
  const user = await userByEmail(env, email);
  const presented = await storedPassword(env, password);
  if (!user?.password_hash || !constantTimeEqual(presented, user.password_hash)) {
    await passwordFailed(env, email);
    return error(401, "invalid_credentials");
  }
  await passwordSucceeded(env, email);
  return finish(env, call.flow, user.id);
}

/** POST /v2/auth/email/signin — `{flow, email, code}`: sign in with a mailed code. */
export async function codeSignIn(request: Request, env: Env): Promise<Response> {
  const call = await open(request, env);
  if (call instanceof Response) return call;
  const email = normalizeEmail(call.body.email);
  if (!email) return error(400, "invalid_request");
  if (!(await spendCode(env, email, "signin", call.body.code))) return error(400, "invalid_code");
  const user = await userByEmail(env, email);
  if (!user) return error(400, "invalid_code");
  return finish(env, call.flow, user.id);
}

/** POST /v2/auth/email/reset — `{flow, email, code, password}`: a new password; every session of the account ends. */
export async function resetPassword(request: Request, env: Env): Promise<Response> {
  if (!env.PASSWORD_PEPPER) return passwordUnavailable();
  const call = await open(request, env);
  if (call instanceof Response) return call;
  const email = normalizeEmail(call.body.email);
  const password = passwordShape(call.body.password);
  if (!email || !password) return error(400, "invalid_request");
  if (!(await spendCode(env, email, "reset", call.body.code))) return error(400, "invalid_code");
  const user = await userByEmail(env, email);
  if (!user) return error(400, "invalid_code");
  await env.DB.batch([
    env.DB.prepare("UPDATE users SET password_hash = ?, updated_at = ? WHERE id = ?").bind(
      await storedPassword(env, password),
      Date.now(),
      user.id,
    ),
    env.DB.prepare("DELETE FROM sessions WHERE user_id = ?").bind(user.id),
    env.DB.prepare("DELETE FROM auth_codes WHERE user_id = ?").bind(user.id),
  ]);
  await passwordSucceeded(env, email);
  return finish(env, call.flow, user.id);
}

/**
 * POST /v2/auth/github/bind — `{pending, email, code}`: bind a verified
 * address to the GitHub identity of this sign-in. An address with an account
 * gains the GitHub link (refused when that account links another GitHub
 * account); otherwise the address goes to the GitHub account's existing user,
 * or to a new user.
 */
export async function bindGitHub(request: Request, env: Env): Promise<Response> {
  const call = await open(request, env);
  if (call instanceof Response) return call;
  const pending = call.pending;
  if (!pending) return error(400, "invalid_request");
  const email = normalizeEmail(call.body.email);
  if (!email) return error(400, "invalid_request");
  // The code comes first, so only the address's owner learns how it is used.
  if (!(await spendCode(env, email, "bind", call.body.code))) return error(400, "invalid_code");
  const byEmail = await userByEmail(env, email);
  const byGitHub = await env.DB.prepare("SELECT id, github_id, email, password_hash FROM users WHERE github_id = ?")
    .bind(pending.github_id)
    .first<UserRow>();
  if (byEmail && byEmail.github_id !== null && byEmail.github_id !== pending.github_id) {
    return error(409, "github_conflict");
  }
  // A GitHub-only account from before e-mail accounts cannot take an address
  // that already has its own account: one of the two would lose its devices.
  if (byEmail && byGitHub && byEmail.id !== byGitHub.id) return error(409, "email_taken");
  if (!byEmail && !emailAllowed(env, email)) return error(403, "not_admitted");

  const now = Date.now();
  let userId: string;
  if (byEmail) {
    await env.DB.prepare("UPDATE users SET github_id = ?, login = ?, avatar_url = ?, updated_at = ? WHERE id = ?")
      .bind(pending.github_id, pending.login, pending.avatar_url, now, byEmail.id)
      .run();
    userId = byEmail.id;
  } else if (byGitHub) {
    const attached = await env.DB.prepare(
      `UPDATE users SET email = ?, email_verified_at = ?, login = ?, avatar_url = ?, updated_at = ?
       WHERE id = ? AND email IS NULL RETURNING id`,
    )
      .bind(email, now, pending.login, pending.avatar_url, now, byGitHub.id)
      .first<{ id: string }>();
    if (!attached) return error(409, "email_taken");
    userId = byGitHub.id;
  } else {
    const created = await env.DB.prepare(
      `INSERT INTO users (id, github_id, email, password_hash, email_verified_at, login, avatar_url, created_at, updated_at)
       VALUES (?, ?, ?, NULL, ?, ?, ?, ?, ?)
       ON CONFLICT DO NOTHING
       RETURNING id`,
    )
      .bind(newToken("u_", 12), pending.github_id, email, now, pending.login, pending.avatar_url, now, now)
      .first<{ id: string }>();
    if (!created) return error(409, "email_taken");
    userId = created.id;
  }
  await env.DB.prepare("DELETE FROM github_pending WHERE token_hash = ?").bind(pending.hash).run();
  return finish(env, call.flow, userId);
}
