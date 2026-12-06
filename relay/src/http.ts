// Response and request helpers.

export function json(body: unknown, status = 200, headers: HeadersInit = {}): Response {
  const out = new Headers(headers);
  out.set("Content-Type", "application/json; charset=utf-8");
  out.set("Cache-Control", "no-store");
  return new Response(JSON.stringify(body), { status, headers: out });
}

/** Errors carry `{error}`: the frontend shows it as the failure line. */
export function error(status: number, message: string, headers: HeadersInit = {}): Response {
  return json({ error: message }, status, headers);
}

export function noContent(headers: HeadersInit = {}): Response {
  const out = new Headers(headers);
  out.set("Cache-Control", "no-store");
  return new Response(null, { status: 204, headers: out });
}

export function redirect(location: string, headers: HeadersInit = {}): Response {
  const out = new Headers(headers);
  out.set("Location", location);
  out.set("Cache-Control", "no-store");
  return new Response(null, { status: 302, headers: out });
}

export function page(status: number, title: string, message: string, headers: HeadersInit = {}): Response {
  const escape = (text: string) =>
    text.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
  const out = new Headers(headers);
  out.set("Content-Type", "text/html; charset=utf-8");
  out.set("Cache-Control", "no-store");
  const body =
    `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">` +
    `<title>${escape(title)}</title>` +
    `<style>:root{color-scheme:light dark}body{max-width:26rem;margin:6rem auto;padding:0 1.5rem;` +
    `font-family:system-ui,sans-serif;line-height:1.6}</style>` +
    `<h1>${escape(title)}</h1><p>${escape(message)}</p>`;
  return new Response(body, { status, headers: out });
}

export class BadRequest extends Error {}

/** Parse a JSON object body of at most `limit` bytes. */
export async function readJsonObject(request: Request, limit = 16 * 1024): Promise<Record<string, unknown>> {
  const text = await request.text();
  if (text.length > limit) throw new BadRequest("request body too large");
  let value: unknown;
  try {
    value = JSON.parse(text);
  } catch {
    throw new BadRequest("request body is not JSON");
  }
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    throw new BadRequest("request body must be a JSON object");
  }
  return value as Record<string, unknown>;
}

export function cookies(request: Request): Map<string, string> {
  const out = new Map<string, string>();
  for (const part of (request.headers.get("Cookie") ?? "").split(";")) {
    const eq = part.indexOf("=");
    if (eq <= 0) continue;
    out.set(part.slice(0, eq).trim(), part.slice(eq + 1).trim());
  }
  return out;
}

export function setCookie(name: string, value: string, maxAgeSeconds: number): string {
  return `${name}=${value}; Path=/; Max-Age=${maxAgeSeconds}; HttpOnly; Secure; SameSite=Lax`;
}

export function clearCookie(name: string): string {
  return setCookie(name, "", 0);
}

/**
 * A browser request that names this origin, or none: cookie-authenticated
 * writes require it, so another site cannot use the session cookie.
 */
export function sameOrigin(request: Request): boolean {
  const own = new URL(request.url).origin;
  const origin = request.headers.get("Origin");
  if (origin !== null && origin !== own) return false;
  const site = request.headers.get("Sec-Fetch-Site");
  if (site !== null && site !== "same-origin" && site !== "none") return false;
  return origin !== null || site !== null;
}

export function isWebSocketUpgrade(request: Request): boolean {
  return request.headers.get("Upgrade")?.toLowerCase() === "websocket";
}
