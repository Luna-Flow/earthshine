// Small WebCrypto helpers shared by the routes, the hub and Web Push.

const encoder = new TextEncoder();

export function utf8(text: string): Uint8Array {
  return encoder.encode(text);
}

export function b64url(bytes: ArrayBuffer | Uint8Array): string {
  const view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  let binary = "";
  for (const byte of view) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** Decode base64url (padding optional). Throws on malformed input. */
export function b64urlDecode(text: string): Uint8Array {
  if (!/^[A-Za-z0-9_-]*={0,2}$/.test(text)) throw new Error("malformed base64url");
  const base64 = text.replace(/=+$/, "").replace(/-/g, "+").replace(/_/g, "/");
  const padded = base64 + "=".repeat((4 - (base64.length % 4)) % 4);
  const binary = atob(padded);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

export function randomBytes(length: number): Uint8Array {
  return crypto.getRandomValues(new Uint8Array(length));
}

/** A fresh bearer credential: the prefix names its kind (`ts_`, `odt_`, …). */
export function newToken(prefix: string, bytes = 32): string {
  return prefix + b64url(randomBytes(bytes));
}

/**
 * A fresh device id: `d_` and 24 lowercase hex digits. Clients put the id in
 * the authority of resource URIs, which URI parsing lowercases, so an id with
 * capitals would no longer name its own device.
 */
export function newDeviceId(): string {
  return "d_" + [...randomBytes(12)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** The stored form of a credential. Tokens carry 256 random bits, so a plain hash suffices. */
export async function hashToken(token: string): Promise<string> {
  return b64url(await crypto.subtle.digest("SHA-256", utf8(token)));
}

/** RFC 7636 S256: BASE64URL(SHA256(ASCII(verifier))). */
export async function pkceChallenge(verifier: string): Promise<string> {
  return b64url(await crypto.subtle.digest("SHA-256", utf8(verifier)));
}

export function constantTimeEqual(a: string, b: string): boolean {
  const left = utf8(a);
  const right = utf8(b);
  if (left.byteLength !== right.byteLength) return false;
  return crypto.subtle.timingSafeEqual(left, right);
}

/** base64url HMAC-SHA256 of `message` under `key`. */
export async function hmac(key: string, message: Uint8Array | string): Promise<string> {
  const cryptoKey = await crypto.subtle.importKey("raw", utf8(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return b64url(await crypto.subtle.sign("HMAC", cryptoKey, typeof message === "string" ? utf8(message) : message));
}

/** A uniformly random six-digit decimal code. */
export function sixDigitCode(): string {
  const limit = 4_294_000_000; // a multiple of 1,000,000: no modulo bias
  for (;;) {
    const value = crypto.getRandomValues(new Uint32Array(1))[0]!;
    if (value < limit) return String(value % 1_000_000).padStart(6, "0");
  }
}
