import { env } from "cloudflare:workers";
import { hashToken } from "../src/crypto";
import { afterEach, describe, expect, it } from "vitest";
import {
  bearer,
  freshUser,
  githubLeg,
  mockGitHub,
  Origin,
  relay,
  s256,
  signIn,
  startAccount,
} from "./helpers";

const Verifier = "v".repeat(20) + "0123456789abcdef0123456789abcdef";

let restore: (() => void) | undefined;
afterEach(() => {
  restore?.();
  restore = undefined;
});

async function codeFor(user = freshUser(), query: Record<string, string> = {}) {
  const github = mockGitHub(user);
  restore = github.restore;
  const { state, cookie, location } = await startAccount({
    state: "clientstate1",
    code_challenge: await s256(Verifier),
    code_challenge_method: "S256",
    port: "48123",
    ...query,
  });
  // The account flow sets no cookie: its system browser need not be the one
  // that finishes the round trip.
  expect(cookie).toBeNull();
  const callback = await relay(`/v1/auth/callback?code=gh-code&state=${encodeURIComponent(state)}`);
  return { callback, location, github };
}

function exchange(code: string | null, verifier: string) {
  return relay("/v2/auth/account/exchange", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ code, code_verifier: verifier }),
  });
}

describe("desktop account sign-in (S256 PKCE)", () => {
  it("sends the browser to GitHub with account selection and only read:user", async () => {
    const { location } = await codeFor();
    expect(location.origin + location.pathname).toBe("https://github.com/login/oauth/authorize");
    expect(location.searchParams.get("client_id")).toBe("test-client-id");
    expect(location.searchParams.get("scope")).toBe("read:user");
    expect(location.searchParams.get("prompt")).toBe("select_account");
    expect(location.searchParams.get("redirect_uri")).toBe(`${Origin}/v1/auth/callback`);
    expect(location.searchParams.get("state")).toMatch(/^os_/);
  });

  it("returns an ac_ code to the loopback port and exchanges it once for a ts_ session", async () => {
    const user = freshUser("octo");
    const { callback, github } = await codeFor(user);
    expect(callback.status).toBe(302);
    const back = new URL(callback.headers.get("Location")!);
    expect(back.origin).toBe("http://127.0.0.1:48123");
    expect(back.pathname).toBe("/cb");
    expect(back.searchParams.get("state")).toBe("clientstate1");
    const code = back.searchParams.get("code")!;
    expect(code.startsWith("ac_")).toBe(true);
    // GitHub's code was redeemed with the configured secret and callback.
    const tokenCall = new URLSearchParams(github.calls[0]!.body);
    expect(tokenCall.get("code")).toBe("gh-code");
    expect(tokenCall.get("client_secret")).toBe("test-client-secret");

    const first = await exchange(code, Verifier);
    expect(first.status).toBe(200);
    const account = (await first.json()) as { token: string; user: Record<string, string> };
    expect(account.token.startsWith("ts_")).toBe(true);
    expect(account.user).toEqual({
      user_id: expect.stringMatching(/^u_/),
      login: user.login,
      avatar_url: `https://avatars.test/${user.id}`,
    });
    const meResponse = await relay("/v2/auth/me", { headers: bearer(account.token) });
    expect(await meResponse.json()).toEqual(account.user);

    // One use only.
    expect((await exchange(code, Verifier)).status).toBe(400);
  });

  it("refuses a wrong verifier and spends the code", async () => {
    const { callback } = await codeFor();
    const code = new URL(callback.headers.get("Location")!).searchParams.get("code");
    expect((await exchange(code, "w".repeat(64))).status).toBe(400);
    expect((await exchange(code, Verifier)).status).toBe(400);
  });

  it("refuses an expired code", async () => {
    const { callback } = await codeFor();
    const code = new URL(callback.headers.get("Location")!).searchParams.get("code");
    await env.DB.prepare("UPDATE auth_codes SET expires_at = 0").run();
    expect((await exchange(code, Verifier)).status).toBe(400);
  });

  it("stores only hashes of codes and sessions", async () => {
    const { token } = await signIn(freshUser());
    const rows = await env.DB.prepare("SELECT token_hash FROM sessions").all<{ token_hash: string }>();
    expect(rows.results.some((row) => row.token_hash === token)).toBe(false);
    expect(rows.results.every((row) => !row.token_hash.startsWith("ts_"))).toBe(true);
  });

  it("returns the code to an allowed app scheme and refuses other return addresses", async () => {
    const github = mockGitHub(freshUser());
    restore = github.restore;
    const challenge = await s256(Verifier);
    const app = await startAccount({
      state: "clientstate1",
      code_challenge: challenge,
      code_challenge_method: "S256",
      scheme: "cn.lunaflow.earthshine",
    });
    const back = await relay(`/v1/auth/callback?code=gh&state=${encodeURIComponent(app.state)}`);
    expect(back.headers.get("Location")).toMatch(/^cn\.lunaflow\.earthshine:\/\/oauth\/complete\?code=ac_/);

    for (const bad of <Record<string, string>[]>[
      { scheme: "https" },
      { scheme: "evil.app" },
      { port: "99999" },
      { port: "80a" },
      {},
    ]) {
      const response = await relay(
        `/v2/auth/account/start?${new URLSearchParams({ state: "clientstate1", code_challenge: challenge, code_challenge_method: "S256", ...bad })}`,
      );
      expect(response.status, JSON.stringify(bad)).toBe(400);
    }
    const plain = await relay(
      `/v2/auth/account/start?${new URLSearchParams({ state: "clientstate1", code_challenge: challenge, code_challenge_method: "plain", port: "4000" })}`,
    );
    expect(plain.status).toBe(400);
  });

  it("keeps the round trip in storage, spends GitHub's state once and rejects a forged one", async () => {
    const github = mockGitHub(freshUser());
    restore = github.restore;
    const { state } = await startAccount({
      state: "clientstate1",
      code_challenge: await s256(Verifier),
      code_challenge_method: "S256",
      port: "48123",
    });
    const stored = (state: string) =>
      env.DB.prepare("SELECT COUNT(*) AS n FROM oauth_flows WHERE state_hash = ?").bind(state).first<{ n: number }>();
    // Only the hash of the state is stored, and the callback removes it.
    expect((await stored(state))!.n).toBe(0);
    expect((await stored(await hashToken(state)))!.n).toBe(1);
    const callback = await relay(`/v1/auth/callback?code=gh-code&state=${encodeURIComponent(state)}`);
    expect(callback.status).toBe(302);
    expect((await stored(await hashToken(state)))!.n).toBe(0);
    const replay = await relay(`/v1/auth/callback?code=gh-code&state=${encodeURIComponent(state)}`);
    expect(replay.status).toBe(400);
    const forged = await relay(`/v1/auth/callback?code=gh-code&state=os_${"A".repeat(43)}`);
    expect(forged.status).toBe(400);
    expect(await relay("/v1/auth/callback?code=gh-code")).toHaveProperty("status", 400);
    // GitHub was asked once, for the genuine callback only.
    expect(github.calls.filter((call) => call.url.includes("access_token"))).toHaveLength(1);
  });

  it("refuses an expired sign-in", async () => {
    const github = mockGitHub(freshUser());
    restore = github.restore;
    const { state } = await startAccount({
      state: "clientstate1",
      code_challenge: await s256(Verifier),
      code_challenge_method: "S256",
      port: "48123",
    });
    await env.DB.prepare("UPDATE oauth_flows SET expires_at = 0").run();
    expect((await relay(`/v1/auth/callback?code=gh&state=${encodeURIComponent(state)}`)).status).toBe(400);
    expect(github.calls).toHaveLength(0);
  });

  it("passes a GitHub denial back to the client without a code", async () => {
    const { state } = await startAccount({
      state: "clientstate1",
      code_challenge: await s256(Verifier),
      code_challenge_method: "S256",
      port: "48123",
    });
    const denied = await relay(`/v1/auth/callback?error=access_denied&state=${encodeURIComponent(state)}`);
    const back = new URL(denied.headers.get("Location")!);
    expect(back.searchParams.get("error")).toBe("access_denied");
    expect(back.searchParams.get("code")).toBeNull();
    expect(back.searchParams.get("state")).toBe("clientstate1");
  });
});

describe("browser sign-in and the cookie session", () => {
  async function browserSignIn(returnTo: string) {
    const github = mockGitHub(freshUser("web"));
    restore = github.restore;
    const leg = githubLeg(await relay(`/v2/auth/login?prompt=select_account&return_to=${encodeURIComponent(returnTo)}`));
    const callback = await relay(`/v1/auth/callback?code=gh&state=${encodeURIComponent(leg.state)}`, {
      headers: { Cookie: leg.cookie! },
    });
    const cookies = callback.headers.getSetCookie();
    const session = cookies.find((c) => c.startsWith("__Host-es_session="))!;
    return { callback, cookie: session.split(";")[0]!, setCookie: session };
  }

  it("sets an HttpOnly session cookie and returns to a same-origin path", async () => {
    const { callback, setCookie } = await browserSignIn("/device/d_1/chat");
    expect(callback.headers.get("Location")).toBe("/device/d_1/chat");
    expect(setCookie).toMatch(/HttpOnly/);
    expect(setCookie).toMatch(/Secure/);
    expect(setCookie).toMatch(/SameSite=Lax/);
  });

  it("binds the round trip to the browser that started it", async () => {
    const github = mockGitHub(freshUser("web"));
    restore = github.restore;
    const leg = githubLeg(await relay("/v2/auth/login?return_to=/"));
    expect(leg.cookie).toMatch(/^__Host-es_oauth_/);
    const elsewhere = await relay(`/v1/auth/callback?code=gh&state=${encodeURIComponent(leg.state)}`);
    expect(elsewhere.status).toBe(400);
    expect(elsewhere.headers.getSetCookie().some((c) => c.startsWith("__Host-es_session="))).toBe(false);
    expect(github.calls).toHaveLength(0);
  });

  it("never returns to another origin", async () => {
    for (const target of ["//evil.test/x", "https://evil.test/", "/\\evil.test"]) {
      const { callback } = await browserSignIn(target);
      expect(callback.headers.get("Location")).toBe("/");
      restore?.();
    }
  });

  it("hands the cookie session to same-origin script as a Bearer credential", async () => {
    const { cookie } = await browserSignIn("/");
    const me = await relay("/v2/auth/me", { headers: { Cookie: cookie } });
    expect(me.status).toBe(200);
    const crossSite = await relay("/v2/auth/session", {
      method: "POST",
      headers: { Cookie: cookie, Origin: "https://evil.test" },
    });
    expect(crossSite.status).toBe(403);
    const sameSite = await relay("/v2/auth/session", {
      method: "POST",
      headers: { Cookie: cookie, Origin },
    });
    expect(sameSite.status).toBe(200);
    const account = (await sameSite.json()) as { token: string; user: { login: string } };
    expect(account.token.startsWith("ts_")).toBe(true);
    const viaBearer = await relay("/v2/auth/me", { headers: bearer(account.token) });
    expect(((await viaBearer.json()) as { login: string }).login).toBe(account.user.login);
  });

  it("never falls back to the cookie after an invalid Bearer", async () => {
    const { cookie } = await browserSignIn("/");
    const me = await relay("/v2/auth/me", { headers: { Cookie: cookie, Authorization: "Bearer ts_not-a-session" } });
    expect(me.status).toBe(401);
    const logout = await relay("/v2/auth/logout", {
      method: "POST",
      headers: { Cookie: cookie, Authorization: "Bearer ts_not-a-session", Origin },
    });
    expect(logout.status).toBe(401);
    // The cookie session survived both.
    expect((await relay("/v2/auth/me", { headers: { Cookie: cookie } })).status).toBe(200);
  });

  it("logs out the presented session only", async () => {
    const desktop = await signIn(freshUser());
    const { cookie } = await browserSignIn("/");
    const out = await relay("/v2/auth/logout", { method: "POST", headers: { Cookie: cookie, Origin } });
    expect(out.status).toBe(204);
    expect((await relay("/v2/auth/me", { headers: { Cookie: cookie } })).status).toBe(401);
    expect((await relay("/v2/auth/me", { headers: bearer(desktop.token) })).status).toBe(200);
    const bearerOut = await relay("/v2/auth/logout", { method: "POST", headers: bearer(desktop.token) });
    expect(bearerOut.status).toBe(204);
    expect((await relay("/v2/auth/me", { headers: bearer(desktop.token) })).status).toBe(401);
  });
});
