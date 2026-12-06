// What the sign-in mail loads from the relay: its header image (Gmail,
// Outlook and 163 drop inline SVG, so the mark and wordmark go as PNG) and
// the app's fonts, for the clients that load web fonts (Apple Mail, Outlook
// for Mac, Thunderbird). Clients that do neither show the alt text and the
// fallback fonts.

import { lockupPng } from "../generated/mail-brand";
import type { Env } from "./env";
import { error } from "./http";
import { consoleFonts } from "./pages";

/** A mail opens in its client's own origin, so its fonts load cross-origin. */
const shared = { "Access-Control-Allow-Origin": "*", "Cache-Control": "public, max-age=86400" };

/** GET /v2/mail/brand-light.png and brand-dark.png */
export function mailBrand(scheme: "light" | "dark"): Response {
  const bytes = Uint8Array.from(atob(lockupPng[scheme]), (c) => c.charCodeAt(0));
  return new Response(bytes, { headers: { ...shared, "Content-Type": "image/png" } });
}

/** GET /v2/mail/fonts/sans.woff2 and serif.woff2: the console's files under a stable name. */
export async function mailFont(env: Env, kind: "sans" | "serif"): Promise<Response> {
  const file = (await consoleFonts(env))[kind];
  if (!file) return error(404, "not found");
  const response = await env.ASSETS.fetch(new Request(`https://assets.local/assets/${file}`));
  if (!response.ok) return error(404, "not found");
  return new Response(response.body, { headers: { ...shared, "Content-Type": "font/woff2" } });
}
