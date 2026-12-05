import { env } from "cloudflare:workers";
import { afterEach, describe, expect, it, vi } from "vitest";
import { encryptPayload, hostPayload, vapidAuthorization } from "../src/push";
import { b64url, bearer, connectHost, freshUser, registerDevice, relay, signIn } from "./helpers";

const enc = new TextEncoder();

/** A browser's push keys: the subscription it would register, and what it decrypts with. */
async function userAgent() {
  const pair = (await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, [
    "deriveBits",
  ])) as CryptoKeyPair;
  const publicRaw = new Uint8Array((await crypto.subtle.exportKey("raw", pair.publicKey)) as ArrayBuffer);
  const auth = crypto.getRandomValues(new Uint8Array(16));
  return { pair, publicRaw, auth, p256dh: b64url(publicRaw), authText: b64url(auth) };
}

async function hkdf(salt: Uint8Array, ikm: Uint8Array, info: Uint8Array, length: number) {
  const key = await crypto.subtle.importKey("raw", ikm, "HKDF", false, ["deriveBits"]);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt, info }, key, length * 8));
}

/** RFC 8291 decryption, as a browser does it. */
async function decrypt(ua: Awaited<ReturnType<typeof userAgent>>, body: Uint8Array): Promise<string> {
  const salt = body.slice(0, 16);
  const recordSize = new DataView(body.buffer, body.byteOffset).getUint32(16);
  expect(recordSize).toBe(4096);
  const idLength = body[20]!;
  const serverPublic = body.slice(21, 21 + idLength);
  const server = await crypto.subtle.importKey("raw", serverPublic, { name: "ECDH", namedCurve: "P-256" }, false, []);
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: "ECDH", public: server } as unknown as SubtleCryptoDeriveKeyAlgorithm, ua.pair.privateKey, 256));
  const info = new Uint8Array([...enc.encode("WebPush: info\0"), ...ua.publicRaw, ...serverPublic]);
  const ikm = await hkdf(ua.auth, shared, info, 32);
  const cek = await hkdf(salt, ikm, enc.encode("Content-Encoding: aes128gcm\0"), 16);
  const nonce = await hkdf(salt, ikm, enc.encode("Content-Encoding: nonce\0"), 12);
  const key = await crypto.subtle.importKey("raw", cek, "AES-GCM", false, ["decrypt"]);
  const plain = new Uint8Array(
    await crypto.subtle.decrypt({ name: "AES-GCM", iv: nonce }, key, body.slice(21 + idLength)),
  );
  expect(plain[plain.length - 1]).toBe(2);
  return new TextDecoder().decode(plain.slice(0, -1));
}

afterEach(() => vi.restoreAllMocks());

describe("Web Push", () => {
  it("encrypts a payload the subscribing browser can decrypt (RFC 8291)", async () => {
    const ua = await userAgent();
    const body = await encryptPayload({ endpoint: "https://push.test/x", p256dh: ua.p256dh, auth: ua.authText }, enc.encode('{"v":1}'));
    expect(await decrypt(ua, body)).toBe('{"v":1}');
  });

  it("signs a VAPID token for the endpoint's origin that verifies with the public key", async () => {
    const header = await vapidAuthorization(env, "https://fcm.googleapis.com/fcm/send/abc");
    const match = /^vapid t=([^,]+), k=(.+)$/.exec(header)!;
    expect(match[2]).toBe(env.VAPID_PUBLIC_KEY);
    const [h, c, s] = match[1]!.split(".") as [string, string, string];
    const decode = (part: string) => Uint8Array.from(atob(part.replace(/-/g, "+").replace(/_/g, "/")), (ch) => ch.charCodeAt(0));
    const claims = JSON.parse(new TextDecoder().decode(decode(c)));
    expect(claims.aud).toBe("https://fcm.googleapis.com");
    expect(claims.exp).toBeGreaterThan(Date.now() / 1000);
    const publicKey = await crypto.subtle.importKey(
      "raw",
      decode(env.VAPID_PUBLIC_KEY!),
      { name: "ECDSA", namedCurve: "P-256" },
      false,
      ["verify"],
    );
    const valid = await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      publicKey,
      decode(s),
      enc.encode(`${h}.${c}`),
    );
    expect(valid).toBe(true);
  });

  it("builds the service worker's payloads and drops unknown events", () => {
    expect(hostPayload({ kind: "finished", session: "s 1", status: "finished", answer: "x".repeat(300) }, "d_1", "Mac", "ja")).toEqual({
      v: 1,
      kind: "finished",
      locale: "ja",
      url: "/device/d_1/chat/session/s%201",
      device_name: "Mac",
      status: "finished",
      answer: "x".repeat(180),
    });
    expect(hostPayload({ kind: "approval", session: "s", tool: "shell", detail: "run ls" }, "d_1", "Mac", "en")).toMatchObject({
      kind: "approval",
      tool: "shell",
      detail: "run ls",
    });
    expect(hostPayload({ kind: "other", session: "s" } as never, "d", "n", "en")).toBeNull();
  });

  it("serves the public key and keeps subscriptions per account", async () => {
    const key = (await (await relay("/v2/push/key")).json()) as { public_key: string };
    expect(key.public_key).toBe(env.VAPID_PUBLIC_KEY);
    const alice = await signIn(freshUser("alice"));
    const ua = await userAgent();
    const subscription = { endpoint: "https://push.test/alice-1", keys: { p256dh: ua.p256dh, auth: ua.authText }, locale: "zh-Hans" };
    expect((await relay("/v2/push/subscription", { method: "PUT", body: JSON.stringify(subscription) })).status).toBe(401);
    const put = await relay("/v2/push/subscription", {
      method: "PUT",
      headers: { ...bearer(alice.token), "Content-Type": "application/json" },
      body: JSON.stringify(subscription),
    });
    expect(put.status).toBe(204);
    expect((await relay("/v2/push/subscription", { method: "PUT", headers: bearer(alice.token), body: "{}" })).status).toBe(400);

    // Signing out removes the session's subscriptions.
    await relay("/v2/auth/logout", { method: "POST", headers: bearer(alice.token) });
    const left = await env.DB.prepare("SELECT COUNT(*) AS n FROM push_subscriptions WHERE endpoint = ?")
      .bind(subscription.endpoint)
      .first<{ n: number }>();
    expect(left!.n).toBe(0);
  });

  it("turns a host's notify frame into an encrypted push to each of the account's subscriptions", async () => {
    const account = await signIn(freshUser("pusher"));
    const ua = await userAgent();
    const endpoint = `https://push.test/${crypto.randomUUID()}`;
    await relay("/v2/push/subscription", {
      method: "PUT",
      headers: { ...bearer(account.token), "Content-Type": "application/json" },
      body: JSON.stringify({ endpoint, keys: { p256dh: ua.p256dh, auth: ua.authText }, locale: "en" }),
    });
    // Captured as plain data: the request belongs to the hub's I/O context, and
    // awaiting a promise it resolves would carry the test into that context.
    const captured: { headers: Record<string, string>; body: Uint8Array }[] = [];
    const original = globalThis.fetch;
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const request = new Request(input as RequestInfo, init);
      if (request.url === endpoint) {
        captured.push({
          headers: Object.fromEntries(request.headers),
          body: new Uint8Array(await request.arrayBuffer()),
        });
        return new Response(null, { status: 201 });
      }
      return original(input as RequestInfo, init);
    });
    const device = await registerDevice(account.token, "Studio");
    const host = await connectHost(device.deviceToken, "Studio");
    host.control.send(
      JSON.stringify({ type: "notify", event: { kind: "finished", session: "s1", status: "finished", answer: "Done." } }),
    );
    await vi.waitFor(() => expect(captured).toHaveLength(1));
    const request = captured[0]!;
    expect(request.headers["content-encoding"]).toBe("aes128gcm");
    expect(request.headers["authorization"]).toMatch(/^vapid t=/);
    const payload = JSON.parse(await decrypt(ua, request.body));
    expect(payload).toEqual({
      v: 1,
      kind: "finished",
      locale: "en",
      url: `/device/${device.id}/chat/session/s1`,
      device_name: "Studio",
      status: "finished",
      answer: "Done.",
    });
    host.control.close();
  });

  it("forgets a subscription the push service reports gone", async () => {
    const account = await signIn(freshUser("gone"));
    const ua = await userAgent();
    const endpoint = `https://push.test/${crypto.randomUUID()}`;
    await relay("/v2/push/subscription", {
      method: "PUT",
      headers: { ...bearer(account.token), "Content-Type": "application/json" },
      body: JSON.stringify({ endpoint, keys: { p256dh: ua.p256dh, auth: ua.authText }, locale: "en" }),
    });
    const original = globalThis.fetch;
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const request = new Request(input as RequestInfo, init);
      return request.url === endpoint ? new Response(null, { status: 410 }) : original(input as RequestInfo, init);
    });
    const test = await relay("/v2/push/test", {
      method: "POST",
      headers: { ...bearer(account.token), "Content-Type": "application/json" },
      body: JSON.stringify({ endpoint }),
    });
    expect(test.status).toBe(410);
    const left = await env.DB.prepare("SELECT COUNT(*) AS n FROM push_subscriptions WHERE endpoint = ?")
      .bind(endpoint)
      .first<{ n: number }>();
    expect(left!.n).toBe(0);
  });
});
