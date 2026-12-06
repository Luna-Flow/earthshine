// Print a fresh VAPID key pair for `wrangler secret put VAPID_PUBLIC_KEY` and
// `wrangler secret put VAPID_PRIVATE_KEY`: the uncompressed P-256 public point
// and the private scalar, both base64url. Run: node scripts/vapid-keys.mjs
const { subtle } = globalThis.crypto;
const pair = await subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign"]);
const publicKey = Buffer.from(await subtle.exportKey("raw", pair.publicKey)).toString("base64url");
const { d } = await subtle.exportKey("jwk", pair.privateKey);
console.log(`VAPID_PUBLIC_KEY=${publicKey}`);
console.log(`VAPID_PRIVATE_KEY=${d}`);
