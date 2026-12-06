// Rate limits of the e-mail sign-in (`auth_limits`, fixed windows).

import type { Env } from "./env";

const Minute = 60 * 1000;
const Hour = 60 * Minute;
const Day = 24 * Hour;

export const Limits = {
  /** Codes (or notices) mailed to one address. */
  emailPerMinute: 1,
  emailPerHour: 5,
  /** Mail requests from one client address. */
  ipPerHour: 20,
  /** Mail actually sent by this relay per UTC day; Resend's free plan allows 100. */
  globalPerDay: 90,
  /** Consecutive password failures of one address before it is locked. */
  passwordFailures: 10,
  passwordLockMs: 15 * Minute,
} as const;

/**
 * Count one event under `key` and report whether it stays within `limit`
 * events per `windowMs`. A window opens with its first event.
 */
async function hit(env: Env, key: string, windowMs: number, limit: number, now: number): Promise<boolean> {
  const row = await env.DB.prepare(
    `INSERT INTO auth_limits (key, window_start, count) VALUES (?1, ?2, 1)
     ON CONFLICT(key) DO UPDATE SET
       count = CASE WHEN auth_limits.window_start <= ?3 THEN 1 ELSE auth_limits.count + 1 END,
       window_start = CASE WHEN auth_limits.window_start <= ?3 THEN ?2 ELSE auth_limits.window_start END
     RETURNING count`,
  )
    .bind(key, now, now - windowMs)
    .first<{ count: number }>();
  return row!.count <= limit;
}

export function clientAddress(request: Request): string {
  return request.headers.get("CF-Connecting-IP") ?? "unknown";
}

/** Count a mail request for `email` from `ip`; false when either is over its limit. */
export async function allowMailRequest(env: Env, email: string, ip: string): Promise<boolean> {
  const now = Date.now();
  await env.DB.prepare("DELETE FROM auth_limits WHERE window_start <= ?").bind(now - 2 * Day).run();
  if (!(await hit(env, `mail-ip:${ip}`, Hour, Limits.ipPerHour, now))) return false;
  if (!(await hit(env, `mail-minute:${email}`, Minute, Limits.emailPerMinute, now))) return false;
  return hit(env, `mail-hour:${email}`, Hour, Limits.emailPerHour, now);
}

/** Count one mail about to be sent against the daily cap; false when the cap is reached. */
export async function allowDailySend(env: Env): Promise<boolean> {
  const now = Date.now();
  const day = new Date(now).toISOString().slice(0, 10);
  return hit(env, `mail-day:${day}`, Day, Limits.globalPerDay, now);
}

/** Whether `email` is locked after too many password failures. */
export async function passwordLocked(env: Env, email: string): Promise<boolean> {
  const row = await env.DB.prepare("SELECT window_start, count FROM auth_limits WHERE key = ?")
    .bind(`password:${email}`)
    .first<{ window_start: number; count: number }>();
  return row !== null && row.count >= Limits.passwordFailures && Date.now() - row.window_start < Limits.passwordLockMs;
}

/** Record a password failure. The window restarts at each failure, so the lock runs from the last one. */
export async function passwordFailed(env: Env, email: string): Promise<void> {
  const now = Date.now();
  await env.DB.prepare(
    `INSERT INTO auth_limits (key, window_start, count) VALUES (?1, ?2, 1)
     ON CONFLICT(key) DO UPDATE SET
       count = CASE WHEN auth_limits.count >= ?3 THEN 1 ELSE auth_limits.count + 1 END,
       window_start = ?2`,
  )
    .bind(`password:${email}`, now, Limits.passwordFailures)
    .run();
}

/** A successful sign-in or password reset clears the failures. */
export async function passwordSucceeded(env: Env, email: string): Promise<void> {
  await env.DB.prepare("DELETE FROM auth_limits WHERE key = ?").bind(`password:${email}`).run();
}
