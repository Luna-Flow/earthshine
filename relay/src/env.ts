import type { DeviceHub } from "./hub";

/** Bindings, variables (wrangler.jsonc) and secrets (`wrangler secret put`). */
export interface Env {
  DB: D1Database;
  DEVICE_HUB: DurableObjectNamespace<DeviceHub>;
  ASSETS: Fetcher;

  /** The public origin, e.g. https://earthshine-relay.luna-flow.workers.dev. GitHub's callback is `<origin>/v1/auth/callback`. */
  PUBLIC_ORIGIN: string;
  /** Comma-separated URL schemes a mobile app may receive its sign-in code on (`<scheme>://oauth/complete`). */
  APP_RETURN_SCHEMES?: string;
  /** Optional comma-separated GitHub logins allowed to sign in; empty admits every GitHub account. */
  ALLOWED_GITHUB_LOGINS?: string;
  /** `sub` claim of VAPID tokens; defaults to PUBLIC_ORIGIN. */
  VAPID_SUBJECT?: string;

  // Secrets.
  GITHUB_CLIENT_ID?: string;
  GITHUB_CLIENT_SECRET?: string;
  SESSION_SECRET?: string;
  VAPID_PUBLIC_KEY?: string;
  VAPID_PRIVATE_KEY?: string;
}
