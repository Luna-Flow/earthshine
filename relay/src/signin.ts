// The relay's sign-in page: an HTML shell and its script (signin/page.ts,
// bundled into generated/signin-script.ts by scripts/build-signin.mjs).

import script from "../generated/signin-script";
import { Text } from "../signin/strings";
import { emailConfigured, flowById } from "./auth";
import type { Env } from "./env";
import { page } from "./http";

const Csp = [
  "default-src 'none'",
  "script-src 'self' 'wasm-unsafe-eval'",
  "style-src 'unsafe-inline'",
  "connect-src 'self'",
  "img-src 'self' data:",
  "form-action 'self'",
  "base-uri 'none'",
  "frame-ancestors 'none'",
].join("; ");

const Style = `
:root{color-scheme:light dark;--bg:#f6f7f9;--card:#fff;--fg:#1b1f24;--muted:#5d6670;--line:#d5dae0;
--accent:#3b5bdb;--accent-fg:#fff;--error:#c92a2a;font-family:system-ui,-apple-system,"Segoe UI",sans-serif}
@media (prefers-color-scheme:dark){:root{--bg:#111316;--card:#1b1e23;--fg:#e8eaed;--muted:#9aa3ad;--line:#343a42;
--accent:#748ffc;--accent-fg:#0b0d10;--error:#ff8787}}
*{box-sizing:border-box}
body{margin:0;min-height:100vh;background:var(--bg);color:var(--fg);display:flex;align-items:flex-start;justify-content:center;
padding:max(1rem,env(safe-area-inset-top)) 1rem 2rem;line-height:1.5}
main{width:100%;max-width:24rem;margin-top:min(12vh,6rem);background:var(--card);border:1px solid var(--line);
border-radius:14px;padding:1.75rem 1.5rem}
.brand{margin:0 0 .25rem;font-size:.85rem;font-weight:600;letter-spacing:.04em;text-transform:uppercase;color:var(--muted)}
h1{font-size:1.35rem;margin:0 0 1.25rem}
.intro{color:var(--muted);margin:-.5rem 0 1.25rem;font-size:.95rem}
form{display:flex;flex-direction:column;gap:.9rem}
.field{display:flex;flex-direction:column;gap:.3rem;font-size:.9rem}
input{font:inherit;font-size:16px;padding:.6rem .7rem;border-radius:8px;border:1px solid var(--line);background:transparent;color:inherit}
input:focus{outline:2px solid var(--accent);outline-offset:1px;border-color:transparent}
.button{display:flex;align-items:center;justify-content:center;gap:.5rem;font:inherit;font-weight:600;padding:.65rem 1rem;
border-radius:8px;border:1px solid transparent;cursor:pointer;text-decoration:none;width:100%}
.primary{background:var(--accent);color:var(--accent-fg)}
.primary:disabled{opacity:.6;cursor:progress}
.secondary{background:transparent;color:var(--fg);border-color:var(--line)}
.secondary:hover{border-color:var(--muted)}
nav{display:flex;flex-direction:column;align-items:flex-start;gap:.35rem;margin-top:1rem}
.link{background:none;border:0;padding:0;font:inherit;font-size:.9rem;color:var(--accent);cursor:pointer;text-align:left}
.link:hover{text-decoration:underline}
.status{margin:0;min-height:1.25rem;font-size:.9rem;color:var(--muted)}
.status.error{color:var(--error)}
.divider{display:flex;align-items:center;gap:.75rem;margin:1.25rem 0 1rem;color:var(--muted);font-size:.85rem}
.divider::before,.divider::after{content:"";flex:1;border-top:1px solid var(--line)}
.github-mark{width:18px;height:18px;background:currentColor;-webkit-mask:var(--gh) center/contain no-repeat;mask:var(--gh) center/contain no-repeat}
:root{--gh:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'%3E%3Cpath d='M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z'/%3E%3C/svg%3E")}
`;

const escape = (text: string) =>
  text.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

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
    `<title>${escape(Text.title)}</title><style>${Style}</style></head>` +
    `<body data-github="${github}" data-email="${email}"><main>` +
    `<p class="brand">${escape(Text.brand)}</p>` +
    `<div id="app"><noscript>${escape(Text.noscript)}</noscript></div></main>` +
    `<script src="/v2/auth/signin.js"></script></body></html>`;
  return new Response(body, { headers: headers("text/html; charset=utf-8") });
}

/** GET /v2/auth/signin.js */
export function signInScript(): Response {
  return new Response(script, { headers: headers("text/javascript; charset=utf-8") });
}
