import type { DeviceHub } from "./hub";

/** Bindings, variables (wrangler.jsonc) and secrets (`wrangler secret put`). */
export interface Env {
  DB: D1Database;
  DEVICE_HUB: DurableObjectNamespace<DeviceHub>;
  ASSETS: Fetcher;

  /** The public origin, https://earthshine.lunaflow.cn in production. GitHub's callback is `<origin>/v1/auth/callback`. */
  PUBLIC_ORIGIN: string;
  /** Comma-separated URL schemes a mobile app may receive its sign-in code on (`<scheme>://oauth/complete`). */
  APP_RETURN_SCHEMES?: string;
  /** Optional comma-separated GitHub logins allowed to sign in; empty admits every GitHub account. */
  ALLOWED_GITHUB_LOGINS?: string;
  /**
   * Optional comma-separated e-mail addresses that may create an account (at
   * sign-up, or when a GitHub sign-in binds a new address); empty admits every
   * address.
   */
  ALLOWED_EMAILS?: string;
  /** Sender of sign-in mail, e.g. `Earthshine <noreply@lunaflow.cn>`, on a domain verified at Resend. */
  MAIL_FROM?: string;
  /** `sub` claim of VAPID tokens; defaults to PUBLIC_ORIGIN. */
  VAPID_SUBJECT?: string;

  // Secrets.
  GITHUB_CLIENT_ID?: string;
  GITHUB_CLIENT_SECRET?: string;
  VAPID_PUBLIC_KEY?: string;
  VAPID_PRIVATE_KEY?: string;
  /** Key of the stored password hashes: HMAC-SHA256(PASSWORD_PEPPER, client Argon2id hash). Never rotate it casually. */
  PASSWORD_PEPPER?: string;
  /** Resend API key for sign-in mail. */
  RESEND_API_KEY?: string;
}
