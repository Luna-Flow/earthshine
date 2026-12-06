import { env } from "cloudflare:workers";
import { hashToken } from "../src/crypto";
import { route } from "../src/index";
import { afterEach, describe, expect, it } from "vitest";
import {
  AccountQuery,
  bearer,
  exchange,
  freshUser,
  githubLeg,
  mockGitHub,
  Origin,
  relay,
  s256,
  signIn,
  startAccount,
  startBrowser,
  type FakeGitHubUser,
} from "./helpers";

const Verifier = "v".repeat(20) + "0123456789abcdef0123456789abcdef";

let restore: (() => void) | undefined;
afterEach(() => {
  restore?.();
  restore = undefined;
});

/** A GitHub user that already signed in once and bound `<login>@example.test`. */
async function boundUser(login = "octo"): Promise<FakeGitHubUser & { user_id: string }> {
  const user = freshUser(login);
  const { user_id } = await signIn(user);
  return { ...user, user_id };
}

/** Account flow through GitHub for an already bound user, up to the callback. */
async function codeFor(user: FakeGitHubUser, query: Record<string, string> = {}) {
  const github = mockGitHub(user);
  restore = github.restore;
  const { flow, cookie } = await startAccount({ code_challenge: await s256(Verifier), ...query });
  // The account flow sets no cookie: its system browser need not be the one
  // that finishes the round trip.
  expect(cookie).toBeNull();
  const { state, location } = await githubLeg(flow);
  const callback = await relay(`/v1/auth/callback?code=gh-code&state=${encodeURIComponent(state)}`);
  return { callback, location, github, flow };
}

describe("the sign-in page", () => {
  it("is where both start routes lead, with the flow id in the URL", async () => {
    const account = await startAccount({ code_challenge: await s256(Verifier) });
    expect(account.flow).toMatch(/^af_/);
    const browser = await startBrowser("/x");
    expect(browser.flow).toMatch(/^af_/);
    expect(browser.cookie).toMatch(/^__Host-es_oauth_/);
    const alias = await relay("/v2/auth/github?return_to=/");
    expect(new URL(alias.headers.get("Location")!, Origin).pathname).toBe("/v2/auth/signin");

    const page = await relay(`/v2/auth/signin?flow=${account.flow}`);
    expect(page.status).toBe(200);
    expect(page.headers.get("Content-Type")).toMatch(/^text\/html/);
    expect(page.headers.get("Content-Security-Policy")).toMatch(/frame-ancestors 'none'/);
    expect(page.headers.get("Referrer-Policy")).toBe("no-referrer");
    const html = await page.text();
    expect(html).toContain('src="/v2/auth/signin.js"');
    expect(html).toContain('data-github="1"');
    expect(html).toContain('data-email="1"');
    expect(html).toContain("color-scheme");

    const script = await relay("/v2/auth/signin.js");
    expect(script.status).toBe(200);
    expect(script.headers.get("Content-Type")).toMatch(/^text\/javascript/);
    expect((await script.text()).length).toBeGreaterThan(1000);
  });

  it("sends a browser sign-in that returns to the account start straight there (iOS)", async () => {
    const start = `/v2/auth/account/start?${new URLSearchParams({ ...AccountQuery, code_challenge: await s256(Verifier) })}`;
    const response = await relay(`/v2/auth/github?prompt=select_account&return_to=${encodeURIComponent(start)}`);
    expect(response.status).toBe(302);
    expect(response.headers.get("Location")).toBe(start);
    expect(response.headers.get("Set-Cookie")).toBeNull();
    const account = await relay(start);
    expect(new URL(account.headers.get("Location")!, Origin).pathname).toBe("/v2/auth/signin");
  });

  it("refuses an unknown, expired or other browser's flow", async () => {
    expect((await relay(`/v2/auth/signin?flow=af_${"A".repeat(43)}`)).status).toBe(400);
    const browser = await startBrowser();
    // Without the binding cookie the flow belongs to another browser.
    expect((await relay(`/v2/auth/signin?flow=${browser.flow}`)).status).toBe(400);
    expect((await relay(`/v2/auth/signin?flow=${browser.flow}`, { headers: { Cookie: browser.cookie! } })).status).toBe(200);
    await env.DB.prepare("UPDATE oauth_flows SET expires_at = 0").run();
    expect((await relay(`/v2/auth/signin?flow=${browser.flow}`, { headers: { Cookie: browser.cookie! } })).status).toBe(400);
  });

  it("stores only the hash of the flow id", async () => {
    const { flow } = await startAccount({ code_challenge: await s256(Verifier) });
    const stored = (key: string) =>
      env.DB.prepare("SELECT COUNT(*) AS n FROM oauth_flows WHERE state_hash = ?").bind(key).first<{ n: number }>();
    expect((await stored(flow))!.n).toBe(0);
    expect((await stored(await hashToken(flow)))!.n).toBe(1);
  });
});

describe("desktop account sign-in (S256 PKCE) through GitHub", () => {
  it("sends the browser to GitHub with account selection and only read:user", async () => {
    const { location } = await codeFor(freshUser());
    expect(location.origin + location.pathname).toBe("https://github.com/login/oauth/authorize");
    expect(location.searchParams.get("client_id")).toBe("test-client-id");
    expect(location.searchParams.get("scope")).toBe("read:user");
    expect(location.searchParams.get("prompt")).toBe("select_account");
    expect(location.searchParams.get("redirect_uri")).toBe(`${Origin}/v1/auth/callback`);
    expect(location.searchParams.get("state")).toMatch(/^os_/);
  });

  it("returns an ac_ code to the loopback port and exchanges it once for a ts_ session", async () => {
    const user = await boundUser("octo");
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
      user_id: user.user_id,
      login: user.login,
      avatar_url: `https://avatars.test/${user.id}`,
    });
    const meResponse = await relay("/v2/auth/me", { headers: bearer(account.token) });
    expect(await meResponse.json()).toEqual(account.user);

    // One use only.
    expect((await exchange(code, Verifier)).status).toBe(400);
  });

  it("spends the flow: a second sign-in method cannot finish it again", async () => {
    const user = await boundUser();
    const { flow } = await codeFor(user);
    expect((await relay(`/v2/auth/signin?flow=${flow}`)).status).toBe(400);
  });

  it("refuses a wrong verifier and spends the code", async () => {
    const { callback } = await codeFor(await boundUser());
    const code = new URL(callback.headers.get("Location")!).searchParams.get("code");
    expect((await exchange(code, "w".repeat(64))).status).toBe(400);
    expect((await exchange(code, Verifier)).status).toBe(400);
  });

  it("refuses an expired code", async () => {
    const { callback } = await codeFor(await boundUser());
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
    const user = await boundUser();
    const github = mockGitHub(user);
    restore = github.restore;
    const challenge = await s256(Verifier);
    const response = await relay(
      `/v2/auth/account/start?${new URLSearchParams({ state: "clientstate1", code_challenge: challenge, code_challenge_method: "S256", scheme: "cn.lunaflow.earthshine" })}`,
    );
    const flow = new URL(response.headers.get("Location")!, Origin).searchParams.get("flow")!;
    const { state } = await githubLeg(flow);
    const back = await relay(`/v1/auth/callback?code=gh&state=${encodeURIComponent(state)}`);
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

  it("stores GitHub's state as a hash, spends it once and rejects a forged one", async () => {
    const github = mockGitHub(await boundUser());
    restore = github.restore;
    const { flow } = await startAccount({ code_challenge: await s256(Verifier) });
    const { state } = await githubLeg(flow);
    const stored = (state: string) =>
      env.DB.prepare("SELECT COUNT(*) AS n FROM oauth_flows WHERE github_state_hash = ?")
        .bind(state)
        .first<{ n: number }>();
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
    // The flow id itself is not a GitHub state.
    expect((await relay(`/v1/auth/callback?code=gh-code&state=${flow}`)).status).toBe(400);
    // GitHub was asked once, for the genuine callback only.
    expect(github.calls.filter((call) => call.url.includes("access_token"))).toHaveLength(1);
  });

  it("refuses an expired sign-in", async () => {
    const github = mockGitHub(freshUser());
    restore = github.restore;
    const { flow } = await startAccount({ code_challenge: await s256(Verifier) });
    const { state } = await githubLeg(flow);
    await env.DB.prepare("UPDATE oauth_flows SET expires_at = 0").run();
    expect((await relay(`/v1/auth/callback?code=gh&state=${encodeURIComponent(state)}`)).status).toBe(400);
    expect((await relay(`/v2/auth/signin/github?flow=${flow}`)).status).toBe(400);
    expect(github.calls).toHaveLength(0);
  });

  it("passes a GitHub denial back to the client without a code", async () => {
    const { flow } = await startAccount({ code_challenge: await s256(Verifier) });
    const { state } = await githubLeg(flow);
    const denied = await relay(`/v1/auth/callback?error=access_denied&state=${encodeURIComponent(state)}`);
    const back = new URL(denied.headers.get("Location")!);
    expect(back.searchParams.get("error")).toBe("access_denied");
    expect(back.searchParams.get("code")).toBeNull();
    expect(back.searchParams.get("state")).toBe("clientstate1");
  });

  it("keeps ALLOWED_GITHUB_LOGINS", async () => {
    const user = await boundUser("outsider");
    const github = mockGitHub(user);
    restore = github.restore;
    const restricted = { ...env, ALLOWED_GITHUB_LOGINS: "someone-else" };
    const start = await route(
      new Request(`${Origin}/v2/auth/account/start?${new URLSearchParams({ state: "clientstate1", code_challenge: await s256(Verifier), code_challenge_method: "S256", port: "48123" })}`),
      restricted,
    );
    const flow = new URL(start.headers.get("Location")!, Origin).searchParams.get("flow")!;
    const leg = await route(new Request(`${Origin}/v2/auth/signin/github?flow=${flow}`), restricted);
    const state = new URL(leg.headers.get("Location")!).searchParams.get("state")!;
    const callback = await route(new Request(`${Origin}/v1/auth/callback?code=gh&state=${state}`), restricted);
    const back = new URL(callback.headers.get("Location")!);
    expect(back.searchParams.get("error")).toBe("access_denied");
    expect(back.searchParams.get("code")).toBeNull();
  });
});

describe("browser sign-in and the cookie session", () => {
  async function browserSignIn(returnTo: string) {
    const user = await boundUser("web");
    const github = mockGitHub(user);
    restore = github.restore;
    const start = await startBrowser(returnTo);
    const leg = await githubLeg(start.flow, start.cookie);
    const callback = await relay(`/v1/auth/callback?code=gh&state=${encodeURIComponent(leg.state)}`, {
      headers: { Cookie: start.cookie! },
    });
    const cookies = callback.headers.getSetCookie();
    const session = cookies.find((c) => c.startsWith("__Host-es_session="))!;
    expect(cookies.some((c) => c.startsWith("__Host-es_oauth_") && /Max-Age=0/.test(c))).toBe(true);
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
    const github = mockGitHub(await boundUser("web"));
    restore = github.restore;
    const start = await startBrowser();
    expect(start.cookie).toMatch(/^__Host-es_oauth_/);
    // Another browser can neither start the GitHub leg nor finish it.
    expect((await relay(`/v2/auth/signin/github?flow=${start.flow}`)).status).toBe(400);
    const leg = await githubLeg(start.flow, start.cookie);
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
