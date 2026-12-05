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

async function hmacKey(secret: string): Promise<CryptoKey> {
  return crypto.subtle.importKey("raw", utf8(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
}

/** `<payload>.<mac>`, both base64url: a tamper-evident value the relay keeps no row for. */
export async function seal(secret: string, value: unknown): Promise<string> {
  const payload = b64url(utf8(JSON.stringify(value)));
  const mac = b64url(await crypto.subtle.sign("HMAC", await hmacKey(secret), utf8(payload)));
  return `${payload}.${mac}`;
}

export async function unseal<T>(secret: string, sealed: string): Promise<T | null> {
  const dot = sealed.indexOf(".");
  if (dot <= 0) return null;
  const payload = sealed.slice(0, dot);
  const mac = sealed.slice(dot + 1);
  const expected = b64url(await crypto.subtle.sign("HMAC", await hmacKey(secret), utf8(payload)));
  if (!constantTimeEqual(mac, expected)) return null;
  try {
    return JSON.parse(new TextDecoder().decode(b64urlDecode(payload))) as T;
  } catch {
    return null;
  }
}
