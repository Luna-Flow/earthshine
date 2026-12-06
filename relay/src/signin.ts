// The relay's sign-in page: an HTML shell and its script (signin/page.ts,
// bundled into generated/signin-script.ts by scripts/build-signin.mjs).

import script from "../generated/signin-script";
import { Text } from "../signin/strings";
import { emailConfigured, flowById } from "./auth";
import type { Env } from "./env";
import { page } from "./http";
import { BrandHeader, escapeHtml as escape, pageFonts, PageStyle } from "./pages";

const Csp = [
  "default-src 'none'",
  "script-src 'self' 'wasm-unsafe-eval'",
  "style-src 'unsafe-inline'",
  "font-src 'self'",
  "connect-src 'self'",
  "img-src 'self' data:",
  "form-action 'self'",
  "base-uri 'none'",
  "frame-ancestors 'none'",
].join("; ");




function headers(contentType: string): Headers {
  return new Headers({
    "Content-Type": contentType,
    "Cache-Control": "no-store",
    "Content-Security-Policy": Csp,
    "Referrer-Policy": "no-referrer",
    "X-Content-Type-Options": "nosniff",
  });
}

/**
 * GET /v2/auth/signin?flow=af_… — the sign-in page. Without `flow` it serves
 * the page for binding an address to a GitHub sign-in, whose token is in the
 * URL fragment.
 */
export async function signInPage(request: Request, env: Env): Promise<Response> {
  const id = new URL(request.url).searchParams.get("flow");
  if (id !== null && !(await flowById(request, env, id))) {
    return page(400, Text.expiredHeading, Text.expiredBody);
  }
  const github = env.GITHUB_CLIENT_ID && env.GITHUB_CLIENT_SECRET ? "1" : "0";
  const email = emailConfigured(env) ? "1" : "0";
  const body =
    `<!doctype html><html lang="en"><head><meta charset="utf-8">` +
    `<meta name="viewport" content="width=device-width,initial-scale=1">` +
    `<meta name="color-scheme" content="light dark"><meta name="robots" content="noindex">` +
    `<title>${escape(Text.title)}</title><style>${await pageFonts(env)}${PageStyle}</style></head>` +
    `<body data-github="${github}" data-email="${email}"><main>` +
    BrandHeader +
    `<div id="app"><noscript>${escape(Text.noscript)}</noscript></div></main>` +
    `<script src="/v2/auth/signin.js"></script></body></html>`;
  return new Response(body, { headers: headers("text/html; charset=utf-8") });
}

/** GET /v2/auth/signin.js */
export function signInScript(): Response {
  return new Response(script, { headers: headers("text/javascript; charset=utf-8") });
}
