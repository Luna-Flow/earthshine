// The look of the relay's own pages (the sign-in page and its plain notices):
// the Desktop app's paper and ink (desktop/styles/palette-*.css), serif
// headings over a sans body, the mark and wordmark on top, and the one
// magenta accent on what the reader acts on. No card: the page is the paper.

import { mark, wordmark } from "./brand";
import type { Env } from "./env";

export const escapeHtml = (text: string) =>
  text.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

export const PageStyle = `
:root{color-scheme:light dark;
--page:#fbfaf7;--field:#f6f4ef;--ink:#1d1b18;--secondary:#45413b;--muted:#6b665e;--border:#e4e0d8;--border-strong:#cfc9bf;
--accent:#9e1084;--accent-soft:#f7eaf4;--on-accent:#fff;--danger:#be2323;--ring:#121114;--moon:#b5179e;
--sans:"IBM Plex Sans","IBM Plex Sans Variable",-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;
--serif:"Source Serif 4","Source Serif 4 Variable","Iowan Old Style","Palatino Linotype",Palatino,Georgia,serif;
--mono:ui-monospace,SFMono-Regular,Menlo,Consolas,"Liberation Mono",monospace}
@media (prefers-color-scheme:dark){:root{
--page:#151418;--field:#1a191e;--ink:#ece9f0;--secondary:#b4afba;--muted:#9a95a1;--border:#2d2a33;--border-strong:#433f4a;
--accent:#e98ad6;--accent-soft:#2e1a2b;--on-accent:#151418;--danger:#fc5950;--ring:#f4f1ec;--moon:#e98ad6}}
*{box-sizing:border-box}
html{background:var(--page)}
body{margin:0;min-height:100vh;background:var(--page);color:var(--ink);font-family:var(--sans);font-size:15px;line-height:1.55;
display:flex;justify-content:center;padding:max(2rem,env(safe-area-inset-top)) 1.5rem 3rem}
main{width:100%;max-width:23rem;margin-top:min(10vh,5rem)}
.brand{display:flex;align-items:center;gap:12px;margin:0 0 2.5rem}
.brand svg{display:block}
.es-mark-ring{stroke:var(--ring)}
.es-mark-moon{fill:var(--moon)}
h1{font-family:var(--serif);font-size:26px;font-weight:600;letter-spacing:-.01em;line-height:1.25;margin:0 0 .5rem}
p{margin:0 0 1rem;color:var(--secondary)}
.lead{margin:0 0 1.75rem;color:var(--secondary)}
.lead strong{color:var(--ink);font-weight:600;word-break:break-all}
form{display:flex;flex-direction:column;gap:1rem;margin:1.5rem 0 0}
.lead+form{margin-top:0}
.field{display:flex;flex-direction:column;gap:.4rem;font-size:13px;font-weight:500;color:var(--secondary)}
input{font:inherit;font-size:16px;color:var(--ink);background:var(--field);border:1px solid var(--border);border-radius:11px;
padding:.7rem .85rem;width:100%;transition:border-color .12s}
input:hover{border-color:var(--border-strong)}
input:focus{outline:none;border-color:var(--accent);box-shadow:0 0 0 3px var(--accent-soft)}
input.code{font-family:var(--mono);font-size:30px;font-weight:600;letter-spacing:.5em;padding:.6rem .5rem .6rem 1rem;text-align:left}
input.code::placeholder{color:var(--border-strong)}
.button{display:flex;align-items:center;justify-content:center;gap:.55rem;width:100%;font:inherit;font-weight:600;
padding:.72rem 1rem;border-radius:11px;border:1px solid transparent;cursor:pointer;text-decoration:none}
.primary{background:var(--accent);color:var(--on-accent)}
.primary:hover{filter:brightness(1.08)}
.primary[aria-busy=true]{opacity:.7;cursor:progress}
.secondary{background:transparent;color:var(--ink);border-color:var(--border)}
.secondary:hover{border-color:var(--border-strong)}
.stack{display:flex;flex-direction:column;gap:.75rem;margin-top:.75rem}
.links{display:flex;flex-wrap:wrap;gap:.35rem 1.25rem;margin-top:1.5rem;font-size:14px}
.link{background:none;border:0;padding:0;font:inherit;color:var(--secondary);cursor:pointer;text-decoration:underline;
text-decoration-color:var(--border-strong);text-underline-offset:3px}
.link:hover{color:var(--ink);text-decoration-color:currentColor}
.quiet{color:var(--muted)}
.status{margin:-.25rem 0 0;min-height:1.4em;font-size:14px;color:var(--muted)}
.status:empty{display:none}
.status.error{color:var(--danger)}
.timer{margin:-.4rem 0 0;font-size:14px;color:var(--muted);font-variant-numeric:tabular-nums}
.timer.expired{color:var(--danger)}
.divider{display:flex;align-items:center;gap:.9rem;margin:1.75rem 0 1rem;color:var(--muted);font-size:13px}
.divider::before,.divider::after{content:"";flex:1;border-top:1px solid var(--border)}
.github-mark{width:18px;height:18px;background:currentColor;-webkit-mask:var(--gh) center/contain no-repeat;mask:var(--gh) center/contain no-repeat}
:root{--gh:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'%3E%3Cpath d='M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z'/%3E%3C/svg%3E")}
`;

/** The mark and the wordmark, as every page starts. */
export const BrandHeader = `<header class="brand">${mark(30)}${wordmark(15)}</header>`;

/** The console's font files under /assets/, as their content-hashed names. */
export interface FontFiles {
  sans?: string;
  serif?: string;
}

let fontFiles: Promise<FontFiles> | null = null;

/**
 * Where the staged browser console keeps the app's sans and serif (their
 * names carry a content hash, so they are read from its app.css once per
 * isolate). Empty when no console is staged.
 */
export function consoleFonts(env: Env): Promise<FontFiles> {
  fontFiles ??= (async () => {
    try {
      const response = await env.ASSETS.fetch(new Request("https://assets.local/assets/app.css"));
      if (!response.ok) return {};
      const css = await response.text();
      const file = (pattern: RegExp) => pattern.exec(css)?.[1];
      return {
        sans: file(/url\("?\.\/(fonts\/ui\/ibm-plex-sans-latin-wght-normal-[A-Za-z0-9]+\.woff2)"?\)/),
        serif: file(/url\("?\.\/(fonts\/ui\/source-serif-4-latin-opsz-normal-[A-Za-z0-9]+\.woff2)"?\)/),
      };
    } catch {
      return {};
    }
  })();
  return fontFiles;
}

/**
 * @font-face rules for the app's sans and serif, pointing at the console's
 * font files. Empty when no console is staged: the pages then fall back to
 * system fonts.
 */
export async function pageFonts(env: Env): Promise<string> {
  const { sans, serif } = await consoleFonts(env);
  let out = "";
  if (sans) out += `@font-face{font-family:"IBM Plex Sans";font-weight:100 700;font-display:swap;src:url(/assets/${sans}) format("woff2")}`;
  if (serif) out += `@font-face{font-family:"Source Serif 4";font-weight:200 900;font-display:swap;src:url(/assets/${serif}) format("woff2")}`;
  return out;
}
