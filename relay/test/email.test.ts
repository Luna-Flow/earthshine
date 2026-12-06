import { env } from "cloudflare:workers";
import { route } from "../src/index";
import { codeMail, expiryTime, ResendSender } from "../src/mail";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  bearer,
  b64url,
  exchange,
  freshIp,
  freshUser,
  githubLeg,
  mockGitHub,
  Origin,
  pagePost,
  pendingOf,
  registerDevice,
  relay,
  s256,
  signIn,
  startAccount,
  startBrowser,
  type FakeGitHubUser,
} from "./helpers";
import { lastCode, mailTo, outbox } from "./mail";

const Verifier = "v".repeat(20) + "0123456789abcdef0123456789abcdef";

let restore: (() => void) | undefined;
beforeEach(async () => {
  outbox.messages.length = 0;
  outbox.failNext = false;
  await env.DB.prepare("DELETE FROM auth_limits").run();
});
afterEach(() => {
  restore?.();
  restore = undefined;
});

let nextEmail = 0;
function freshEmail(name = "user"): string {
  nextEmail += 1;
  return `${name.toLowerCase()}${nextEmail}@example.test`;
}

/** Let the one-message-a-minute limit pass, as if a minute went by. */
async function nextMinute() {
  await env.DB.prepare("DELETE FROM auth_limits WHERE key LIKE 'mail-minute:%'").run();
}

/** What the page sends for a password: any 32 bytes, base64url (the client's Argon2id output). */
function clientHash(seed: string): string {
  const bytes = new Uint8Array(32);
  for (let i = 0; i < seed.length; i++) bytes[i % 32]! ^= seed.charCodeAt(i);
  bytes[31] = 7;
  return b64url(bytes);
}

async function accountFlow() {
  const { flow } = await startAccount({ code_challenge: await s256(Verifier) });
  return { flow, cookie: null as string | null };
}

/** Follow a finished flow's `{redirect}` to the loopback and exchange the `ac_` there. */
async function redeem(response: Response): Promise<{ token: string; user: { user_id: string; login: string; avatar_url: string } }> {
  expect(response.status, await response.clone().text()).toBe(200);
  const { redirect } = (await response.json()) as { redirect: string };
  const back = new URL(redirect);
  expect(back.origin + back.pathname).toBe("http://127.0.0.1:48123/cb");
  expect(back.searchParams.get("state")).toBe("clientstate1");
  const code = back.searchParams.get("code")!;
  expect(code).toMatch(/^ac_/);
  const exchanged = await exchange(code, Verifier);
  expect(exchanged.status).toBe(200);
  return (await exchanged.json()) as { token: string; user: { user_id: string; login: string; avatar_url: string } };
}

/** Sign up `email` with `password` through the account flow; the new session. */
async function signUp(email: string, password = "pw-1") {
  const { flow } = await accountFlow();
  const ip = freshIp();
  expect((await pagePost("/v2/auth/email/code", { flow, email, purpose: "signup" }, null, ip)).status).toBe(200);
  const account = await redeem(
    await pagePost("/v2/auth/email/signup", { flow, email, code: lastCode(email), password: clientHash(password) }, null, ip),
  );
  await nextMinute();
  return account;
}

describe("sign-up", () => {
  it("mails a code, creates the account and ends the account flow with an ac_ code", async () => {
    const email = freshEmail("Ada");
    const { flow } = await accountFlow();
    const sent = await pagePost("/v2/auth/email/code", { flow, email: `  ${email.toUpperCase()} `, purpose: "signup" });
    expect(sent.status).toBe(200);
    expect(mailTo(email)).toHaveLength(1);
    expect(mailTo(email)[0]!.subject).toMatch(/^\d{6} is your Earthshine code$/);
    const account = await redeem(
      await pagePost("/v2/auth/email/signup", { flow, email, code: lastCode(email), password: clientHash("pw") }),
    );
    expect(account.user).toEqual({ user_id: expect.stringMatching(/^u_/), login: email.split("@")[0], avatar_url: "" });
    const me = await relay("/v2/auth/me", { headers: bearer(account.token) });
    expect(await me.json()).toEqual(account.user);
    const row = await env.DB.prepare("SELECT email, github_id, password_hash, email_verified_at FROM users WHERE id = ?")
      .bind(account.user.user_id)
      .first<{ email: string; github_id: number | null; password_hash: string; email_verified_at: number }>();
    expect(row!.email).toBe(email);
    expect(row!.github_id).toBeNull();
    expect(row!.email_verified_at).toBeGreaterThan(0);
    // The relay keeps a keyed hash, never what the client sent.
    expect(row!.password_hash).not.toBe(clientHash("pw"));
    expect(row!.password_hash).toMatch(/^[A-Za-z0-9_-]{43}$/);
  });

  it("ends the browser flow with the session cookie", async () => {
    const email = freshEmail();
    const start = await startBrowser("/device/d_1/chat");
    await pagePost("/v2/auth/email/code", { flow: start.flow, email, purpose: "signup" }, start.cookie);
    const done = await pagePost(
      "/v2/auth/email/signup",
      { flow: start.flow, email, code: lastCode(email), password: clientHash("pw") },
      start.cookie,
    );
    expect(done.status).toBe(200);
    expect(await done.json()).toEqual({ redirect: "/device/d_1/chat" });
    const session = done.headers.getSetCookie().find((c) => c.startsWith("__Host-es_session="))!;
    expect(session).toMatch(/HttpOnly/);
    expect(done.headers.getSetCookie().some((c) => c.startsWith("__Host-es_oauth_") && /Max-Age=0/.test(c))).toBe(true);
    const me = await relay("/v2/auth/me", { headers: { Cookie: session.split(";")[0]! } });
    expect(((await me.json()) as { login: string }).login).toBe(email.split("@")[0]);
  });

  it("refuses a browser flow's request from another browser", async () => {
    const email = freshEmail();
    const start = await startBrowser();
    const elsewhere = await pagePost("/v2/auth/email/code", { flow: start.flow, email, purpose: "signup" });
    expect(elsewhere.status).toBe(400);
    expect(await elsewhere.json()).toEqual({ error: "flow_expired" });
    expect(mailTo(email)).toHaveLength(0);
  });

  it("answers an existing address identically and mails it a notice, not a code", async () => {
    const email = freshEmail();
    await signUp(email);
    outbox.messages.length = 0;
    const { flow } = await accountFlow();
    const known = await pagePost("/v2/auth/email/code", { flow, email, purpose: "signup" }, null, freshIp());
    const unknown = await pagePost("/v2/auth/email/code", { flow, email: freshEmail(), purpose: "signup" }, null, freshIp());
    expect(known.status).toBe(unknown.status);
    expect(await known.text()).toBe(await unknown.text());
    expect(mailTo(email)).toHaveLength(1);
    expect(mailTo(email)[0]!.subject).toBe("You already have an Earthshine account");
    expect(/\b\d{6}\b/.test(mailTo(email)[0]!.text)).toBe(false);
    // Colours in the markup are hex digits: look at the text the HTML shows.
    const shown = mailTo(email)[0]!.html.replace(/<style>.*?<\/style>|<[^>]*>/gs, "");
    expect(/\b\d{6}\b/.test(shown)).toBe(false);
    const attempt = await pagePost("/v2/auth/email/signup", { flow, email, code: "000000", password: clientHash("x") });
    expect(attempt.status).toBe(400);
  });

  it("validates the password hash shape and the address", async () => {
    const email = freshEmail();
    const { flow } = await accountFlow();
    await pagePost("/v2/auth/email/code", { flow, email, purpose: "signup" });
    for (const password of ["short", "hunter22", clientHash("x") + "A", 12]) {
      const response = await pagePost("/v2/auth/email/signup", { flow, email, code: lastCode(email), password });
      expect(response.status, String(password)).toBe(400);
    }
    const bad = await pagePost("/v2/auth/email/code", { flow, email: "not-an-address", purpose: "signup" });
    expect(await bad.json()).toEqual({ error: "invalid_email" });
  });

  it("requires a same-origin request", async () => {
    const { flow } = await accountFlow();
    const response = await relay("/v2/auth/email/code", {
      method: "POST",
      headers: { "Content-Type": "application/json", Origin: "https://evil.test" },
      body: JSON.stringify({ flow, email: freshEmail(), purpose: "signup" }),
    });
    expect(response.status).toBe(403);
  });

  it("admits only ALLOWED_EMAILS when it is set", async () => {
    const restricted = { ...env, ALLOWED_EMAILS: "Chosen@Example.test, other@example.test" };
    const { flow } = await accountFlow();
    const post = (path: string, body: Record<string, unknown>) =>
      route(
        new Request(Origin + path, {
          method: "POST",
          headers: { "Content-Type": "application/json", Origin, "CF-Connecting-IP": freshIp() },
          body: JSON.stringify({ flow, ...body }),
        }),
        restricted,
      );
    const refused = await post("/v2/auth/email/code", { email: freshEmail(), purpose: "signup" });
    expect(refused.status).toBe(403);
    expect(await refused.json()).toEqual({ error: "not_admitted" });
    expect((await post("/v2/auth/email/code", { email: "chosen@example.test", purpose: "signup" })).status).toBe(200);
    const done = await post("/v2/auth/email/signup", {
      email: "chosen@example.test",
      code: lastCode("chosen@example.test"),
      password: clientHash("pw"),
    });
    expect(done.status).toBe(200);
  });
});

describe("password sign-in", () => {
  it("signs in with the right password and refuses a wrong one or an unknown address alike", async () => {
    const email = freshEmail();
    const first = await signUp(email, "right");
    const { flow } = await accountFlow();
    const wrong = await pagePost("/v2/auth/email/password", { flow, email, password: clientHash("wrong") });
    const unknown = await pagePost("/v2/auth/email/password", { flow, email: freshEmail(), password: clientHash("right") });
    expect(wrong.status).toBe(401);
    expect(await wrong.text()).toBe(await unknown.text());
    const account = await redeem(
      await pagePost("/v2/auth/email/password", { flow, email: ` ${email.toUpperCase()}`, password: clientHash("right") }),
    );
    expect(account.user.user_id).toBe(first.user.user_id);
  });

  it("locks an address for 15 minutes after 10 consecutive failures", async () => {
    const email = freshEmail();
    await signUp(email, "right");
    const { flow } = await accountFlow();
    for (let i = 0; i < 10; i++) {
      expect((await pagePost("/v2/auth/email/password", { flow, email, password: clientHash(`no${i}`) })).status).toBe(401);
    }
    const locked = await pagePost("/v2/auth/email/password", { flow, email, password: clientHash("right") });
    expect(locked.status).toBe(429);
    expect(await locked.json()).toEqual({ error: "locked" });
    // Fifteen minutes later the right password works and clears the count.
    await env.DB.prepare("UPDATE auth_limits SET window_start = window_start - 15 * 60 * 1000 WHERE key = ?")
      .bind(`password:${email}`)
      .run();
    await redeem(await pagePost("/v2/auth/email/password", { flow, email, password: clientHash("right") }));
    const row = await env.DB.prepare("SELECT COUNT(*) AS n FROM auth_limits WHERE key = ?").bind(`password:${email}`).first<{ n: number }>();
    expect(row!.n).toBe(0);
  });

  it("resets the failure count on success", async () => {
    const email = freshEmail();
    await signUp(email, "right");
    for (let round = 0; round < 2; round++) {
      const { flow } = await accountFlow();
      for (let i = 0; i < 9; i++) {
        await pagePost("/v2/auth/email/password", { flow, email, password: clientHash(`no${i}`) });
      }
      await redeem(await pagePost("/v2/auth/email/password", { flow, email, password: clientHash("right") }));
    }
  });
});

describe("code sign-in", () => {
  it("signs in with a mailed code, once", async () => {
    const email = freshEmail();
    const first = await signUp(email);
    const { flow } = await accountFlow();
    expect((await pagePost("/v2/auth/email/code", { flow, email, purpose: "signin" }, null, freshIp())).status).toBe(200);
    const code = lastCode(email);
    const account = await redeem(await pagePost("/v2/auth/email/signin", { flow, email, code }));
    expect(account.user.user_id).toBe(first.user.user_id);
    const again = await accountFlow();
    const replay = await pagePost("/v2/auth/email/signin", { flow: again.flow, email, code });
    expect(replay.status).toBe(400);
    expect(await replay.json()).toEqual({ error: "invalid_code" });
  });

  it("answers an unknown address identically and mails nothing", async () => {
    const email = freshEmail();
    const { flow } = await accountFlow();
    const response = await pagePost("/v2/auth/email/code", { flow, email, purpose: "signin" });
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ ok: true });
    expect(mailTo(email)).toHaveLength(0);
  });

  it("refuses an expired code", async () => {
    const email = freshEmail();
    await signUp(email);
    const { flow } = await accountFlow();
    await pagePost("/v2/auth/email/code", { flow, email, purpose: "signin" }, null, freshIp());
    await env.DB.prepare("UPDATE email_codes SET expires_at = 0 WHERE email = ?").bind(email).run();
    expect((await pagePost("/v2/auth/email/signin", { flow, email, code: lastCode(email) })).status).toBe(400);
  });

  it("ends a code after five wrong tries", async () => {
    const email = freshEmail();
    await signUp(email);
    const { flow } = await accountFlow();
    await pagePost("/v2/auth/email/code", { flow, email, purpose: "signin" }, null, freshIp());
    const code = lastCode(email);
    const wrong = code === "000000" ? "111111" : "000000";
    for (let i = 0; i < 5; i++) {
      expect((await pagePost("/v2/auth/email/signin", { flow, email, code: wrong })).status).toBe(400);
    }
    expect((await pagePost("/v2/auth/email/signin", { flow, email, code })).status).toBe(400);
  });

  it("replaces the previous code with a new one", async () => {
    const email = freshEmail();
    await signUp(email);
    const { flow } = await accountFlow();
    await pagePost("/v2/auth/email/code", { flow, email, purpose: "signin" }, null, freshIp());
    const old = lastCode(email);
    await nextMinute();
    await pagePost("/v2/auth/email/code", { flow, email, purpose: "signin" }, null, freshIp());
    const fresh = lastCode(email);
    const rows = await env.DB.prepare("SELECT COUNT(*) AS n FROM email_codes WHERE email = ?").bind(email).first<{ n: number }>();
    expect(rows!.n).toBe(1);
    if (old !== fresh) expect((await pagePost("/v2/auth/email/signin", { flow, email, code: old })).status).toBe(400);
    await redeem(await pagePost("/v2/auth/email/signin", { flow, email, code: fresh }));
  });

  it("keeps codes of different purposes apart", async () => {
    const email = freshEmail();
    await signUp(email);
    const { flow } = await accountFlow();
    await pagePost("/v2/auth/email/code", { flow, email, purpose: "reset" }, null, freshIp());
    expect((await pagePost("/v2/auth/email/signin", { flow, email, code: lastCode(email) })).status).toBe(400);
  });
});

describe("password reset", () => {
  it("sets a new password, ends every session and signs in", async () => {
    const email = freshEmail();
    const first = await signUp(email, "old");
    const second = await (async () => {
      const { flow } = await accountFlow();
      return redeem(await pagePost("/v2/auth/email/password", { flow, email, password: clientHash("old") }));
    })();
    const device = await registerDevice(first.token);
    expect((await relay("/v2/auth/me", { headers: bearer(second.token) })).status).toBe(200);

    const { flow } = await accountFlow();
    expect((await pagePost("/v2/auth/email/code", { flow, email, purpose: "reset" }, null, freshIp())).status).toBe(200);
    const after = await redeem(
      await pagePost("/v2/auth/email/reset", { flow, email, code: lastCode(email), password: clientHash("new") }),
    );
    expect(after.user.user_id).toBe(first.user.user_id);
    expect((await relay("/v2/auth/me", { headers: bearer(first.token) })).status).toBe(401);
    expect((await relay("/v2/auth/me", { headers: bearer(second.token) })).status).toBe(401);
    expect((await relay("/v2/auth/me", { headers: bearer(after.token) })).status).toBe(200);
    // Devices are not sessions: remote access stays enabled.
    const devices = (await (await relay("/v2/devices", { headers: bearer(after.token) })).json()) as { devices: { id: string }[] };
    expect(devices.devices.map((d) => d.id)).toContain(device.id);

    const again = await accountFlow();
    expect((await pagePost("/v2/auth/email/password", { flow: again.flow, email, password: clientHash("old") })).status).toBe(401);
    await redeem(await pagePost("/v2/auth/email/password", { flow: again.flow, email, password: clientHash("new") }));
  });

  it("mails an unknown address nothing", async () => {
    const email = freshEmail();
    const { flow } = await accountFlow();
    expect((await pagePost("/v2/auth/email/code", { flow, email, purpose: "reset" })).status).toBe(200);
    expect(mailTo(email)).toHaveLength(0);
  });
});

describe("mail limits", () => {
  it("sends one message a minute to an address", async () => {
    const email = freshEmail();
    const { flow } = await accountFlow();
    expect((await pagePost("/v2/auth/email/code", { flow, email, purpose: "signup" }, null, freshIp())).status).toBe(200);
    const second = await pagePost("/v2/auth/email/code", { flow, email, purpose: "signup" }, null, freshIp());
    expect(second.status).toBe(429);
    expect(await second.json()).toEqual({ error: "rate_limited" });
    expect(mailTo(email)).toHaveLength(1);
  });

  it("sends five messages an hour to an address", async () => {
    const email = freshEmail();
    const { flow } = await accountFlow();
    for (let i = 0; i < 5; i++) {
      await nextMinute();
      expect((await pagePost("/v2/auth/email/code", { flow, email, purpose: "signup" }, null, freshIp())).status).toBe(200);
    }
    await nextMinute();
    expect((await pagePost("/v2/auth/email/code", { flow, email, purpose: "signup" }, null, freshIp())).status).toBe(429);
    expect(mailTo(email)).toHaveLength(5);
  });

  it("counts requests that mail nothing, so limits reveal no account", async () => {
    const email = freshEmail();
    const { flow } = await accountFlow();
    expect((await pagePost("/v2/auth/email/code", { flow, email, purpose: "signin" }, null, freshIp())).status).toBe(200);
    expect((await pagePost("/v2/auth/email/code", { flow, email, purpose: "signin" }, null, freshIp())).status).toBe(429);
  });

  it("takes twenty requests an hour from one client address", async () => {
    const ip = freshIp();
    const { flow } = await accountFlow();
    for (let i = 0; i < 20; i++) {
      expect((await pagePost("/v2/auth/email/code", { flow, email: freshEmail(), purpose: "signin" }, null, ip)).status).toBe(200);
    }
    expect((await pagePost("/v2/auth/email/code", { flow, email: freshEmail(), purpose: "signin" }, null, ip)).status).toBe(429);
    expect((await pagePost("/v2/auth/email/code", { flow, email: freshEmail(), purpose: "signin" }, null, freshIp())).status).toBe(200);
  });

  it("stops sending at the daily cap", async () => {
    const day = new Date().toISOString().slice(0, 10);
    await env.DB.prepare("INSERT INTO auth_limits (key, window_start, count) VALUES (?, ?, 90)")
      .bind(`mail-day:${day}`, Date.now())
      .run();
    const email = freshEmail();
    const { flow } = await accountFlow();
    const response = await pagePost("/v2/auth/email/code", { flow, email, purpose: "signup" });
    expect(response.status).toBe(503);
    expect(await response.json()).toEqual({ error: "daily_mail_limit" });
    expect(mailTo(email)).toHaveLength(0);
  });

  it("forgets the code when the mail cannot be sent", async () => {
    const email = freshEmail();
    const { flow } = await accountFlow();
    outbox.failNext = true;
    const response = await pagePost("/v2/auth/email/code", { flow, email, purpose: "signup" });
    expect(response.status).toBe(502);
    const rows = await env.DB.prepare("SELECT COUNT(*) AS n FROM email_codes WHERE email = ?").bind(email).first<{ n: number }>();
    expect(rows!.n).toBe(0);
  });
});

describe("an unconfigured relay", () => {
  it("answers 503 on mail and password routes", async () => {
    const { flow } = await accountFlow();
    const post = (path: string, body: Record<string, unknown>, override: Record<string, unknown>) =>
      route(
        new Request(Origin + path, {
          method: "POST",
          headers: { "Content-Type": "application/json", Origin },
          body: JSON.stringify({ flow, ...body }),
        }),
        { ...env, ...override },
      );
    const noMail = await post("/v2/auth/email/code", { email: freshEmail(), purpose: "signup" }, { RESEND_API_KEY: undefined });
    expect(noMail.status).toBe(503);
    expect(await noMail.json()).toEqual({ error: "mail_unavailable" });
    const noPepper = await post(
      "/v2/auth/email/password",
      { email: freshEmail(), password: clientHash("x") },
      { PASSWORD_PEPPER: undefined },
    );
    expect(noPepper.status).toBe(503);
    expect(await noPepper.json()).toEqual({ error: "password_unavailable" });
    // The page then offers GitHub alone.
    const page = await route(new Request(`${Origin}/v2/auth/signin?flow=${flow}`), { ...env, RESEND_API_KEY: undefined });
    expect(await page.text()).toContain('data-email="0"');
  });

  it("sends through Resend's API", async () => {
    const calls: Request[] = [];
    const spy = vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      calls.push(new Request(input as RequestInfo, init));
      return Response.json({ id: "x" });
    });
    try {
      await new ResendSender("re_key", "Earthshine <noreply@lunaflow.cn>").send({ to: "a@b.test", subject: "s", text: "t", html: "<p>t</p>" });
    } finally {
      spy.mockRestore();
    }
    expect(calls[0]!.url).toBe("https://api.resend.com/emails");
    expect(calls[0]!.headers.get("Authorization")).toBe("Bearer re_key");
    expect(await calls[0]!.json()).toEqual({ from: "Earthshine <noreply@lunaflow.cn>", to: ["a@b.test"], subject: "s", text: "t", html: "<p>t</p>" });
  });

  it("mails the code as text and as HTML", () => {
    const expiresAt = Date.UTC(2026, 11, 6, 8, 42);
    const message = codeMail("a@b.test", "signin", "042917", { origin: "https://earthshine.lunaflow.cn", expiresAt, timeZone: "Asia/Shanghai" });
    expect(message.subject).toBe("042917 is your Earthshine code");
    expect(message.text).toContain("Your code: 042917");
    expect(message.text).toContain("Valid until 16:42");
    expect(message.html).toContain(">042917</div>");
    expect(message.html).toContain("user-select:all");
    expect(message.html).toContain("Sign in to Earthshine");
    expect(message.html).toContain("on earthshine.lunaflow.cn.");
    // Gmail, Outlook and 163 drop inline SVG: the header is an image from the relay.
    expect(message.html).toContain('src="https://earthshine.lunaflow.cn/v2/mail/brand-light.png"');
    expect(message.html).toContain('alt="Earthshine"');
    expect(message.html).not.toContain("<svg");
    expect(message.html).toContain("url(https://earthshine.lunaflow.cn/v2/mail/fonts/sans.woff2)");
    expect(message.html).not.toContain("<script");
  });

  it("serves the mail's header image to any origin", async () => {
    for (const scheme of ["light", "dark"]) {
      const response = await route(new Request(`${Origin}/v2/mail/brand-${scheme}.png`), env);
      expect(response.status).toBe(200);
      expect(response.headers.get("Content-Type")).toBe("image/png");
      expect(response.headers.get("Access-Control-Allow-Origin")).toBe("*");
      const bytes = new Uint8Array(await response.arrayBuffer());
      expect([...bytes.slice(1, 4)]).toEqual([0x50, 0x4e, 0x47]);
    }
  });

  it("shows the expiry in the asker's zone, or in UTC", () => {
    const at = Date.UTC(2026, 11, 6, 8, 42);
    expect(expiryTime(at, "Asia/Shanghai")).toBe("16:42");
    expect(expiryTime(at)).toBe("08:42 UTC");
    expect(expiryTime(at, "Not/AZone")).toBe("08:42 UTC");
  });
});

describe("GitHub sign-in binds an e-mail address", () => {
  /** Account flow through GitHub for `user`, up to the callback. */
  async function viaGitHub(user: FakeGitHubUser) {
    const github = mockGitHub(user);
    restore = github.restore;
    const { flow } = await accountFlow();
    const { state } = await githubLeg(flow);
    return relay(`/v1/auth/callback?code=gh&state=${encodeURIComponent(state)}`);
  }

  async function bind(pending: string, email: string) {
    const ip = freshIp();
    expect((await pagePost("/v2/auth/email/code", { pending, email, purpose: "bind" }, null, ip)).status).toBe(200);
    const response = await pagePost("/v2/auth/github/bind", { pending, email, code: lastCode(email.toLowerCase()) }, null, ip);
    await nextMinute();
    return response;
  }

  it("asks a new GitHub account for an address and creates the user on verification", async () => {
    const user = freshUser("newgh");
    const pending = pendingOf(await viaGitHub(user));
    expect(pending.pending).toMatch(/^gb_/);
    expect(pending.login).toBe(user.login);
    // Nothing is created before the address is verified.
    expect(await env.DB.prepare("SELECT id FROM users WHERE github_id = ?").bind(user.id).first()).toBeNull();
    const email = freshEmail();
    const account = await redeem(await bind(pending.pending, email));
    expect(account.user.login).toBe(user.login);
    expect(account.user.avatar_url).toBe(`https://avatars.test/${user.id}`);
    const row = await env.DB.prepare("SELECT github_id, email, password_hash FROM users WHERE id = ?")
      .bind(account.user.user_id)
      .first<{ github_id: number; email: string; password_hash: string | null }>();
    expect(row).toEqual({ github_id: user.id, email, password_hash: null });

    // Next time GitHub signs straight in.
    const direct = await viaGitHub(user);
    expect(direct.headers.get("Location")).toMatch(/^http:\/\/127\.0\.0\.1:48123\/cb\?code=ac_/);
    // And the address signs in with a code; it has no password.
    restore?.();
    restore = undefined;
    const { flow } = await accountFlow();
    expect((await pagePost("/v2/auth/email/password", { flow, email, password: clientHash("x") })).status).toBe(401);
    await pagePost("/v2/auth/email/code", { flow, email, purpose: "signin" }, null, freshIp());
    const viaCode = await redeem(await pagePost("/v2/auth/email/signin", { flow, email, code: lastCode(email) }));
    expect(viaCode.user.user_id).toBe(account.user.user_id);
  });

  it("links GitHub to an existing e-mail account", async () => {
    const email = freshEmail();
    const existing = await signUp(email, "pw");
    const user = freshUser("linker");
    const pending = pendingOf(await viaGitHub(user));
    const account = await redeem(await bind(pending.pending, email.toUpperCase()));
    expect(account.user.user_id).toBe(existing.user.user_id);
    const row = await env.DB.prepare("SELECT github_id FROM users WHERE id = ?").bind(existing.user.user_id).first<{ github_id: number }>();
    expect(row!.github_id).toBe(user.id);
    // The password still works.
    const { flow } = await accountFlow();
    await redeem(await pagePost("/v2/auth/email/password", { flow, email, password: clientHash("pw") }));
  });

  it("asks a GitHub-only account from before e-mail accounts to bind, keeping its user and devices", async () => {
    const user = freshUser("legacy");
    const now = Date.now();
    await env.DB.prepare(
      "INSERT INTO users (id, github_id, login, avatar_url, created_at, updated_at) VALUES ('u_legacy', ?, ?, '', ?, ?)",
    )
      .bind(user.id, user.login, now, now)
      .run();
    await env.DB.prepare("INSERT INTO devices (id, user_id, token_hash, name, created_at) VALUES ('d_legacy', 'u_legacy', 'th-legacy', 'Mac', ?)")
      .bind(now)
      .run();
    const pending = pendingOf(await viaGitHub(user));
    const email = freshEmail();
    const account = await redeem(await bind(pending.pending, email));
    expect(account.user.user_id).toBe("u_legacy");
    const row = await env.DB.prepare("SELECT email FROM users WHERE id = 'u_legacy'").first<{ email: string }>();
    expect(row!.email).toBe(email);
    const devices = (await (await relay("/v2/devices", { headers: bearer(account.token) })).json()) as { devices: { id: string }[] };
    expect(devices.devices.map((d) => d.id)).toEqual(["d_legacy"]);
  });

  it("refuses an address whose account links another GitHub account", async () => {
    const owner = freshUser("owner");
    await signIn(owner);
    await nextMinute();
    const email = `${owner.login}@example.test`;
    const pending = pendingOf(await viaGitHub(freshUser("intruder")));
    const response = await bind(pending.pending, email);
    expect(response.status).toBe(409);
    expect(await response.json()).toEqual({ error: "github_conflict" });
  });

  it("refuses to give a legacy GitHub account an address that has its own account", async () => {
    const email = freshEmail();
    await signUp(email);
    const user = freshUser("legacy2");
    const now = Date.now();
    await env.DB.prepare(
      "INSERT INTO users (id, github_id, login, avatar_url, created_at, updated_at) VALUES ('u_legacy2', ?, ?, '', ?, ?)",
    )
      .bind(user.id, user.login, now, now)
      .run();
    const pending = pendingOf(await viaGitHub(user));
    const response = await bind(pending.pending, email);
    expect(response.status).toBe(409);
    expect(await response.json()).toEqual({ error: "email_taken" });
  });

  it("checks ALLOWED_EMAILS when binding creates an account", async () => {
    const pending = pendingOf(await viaGitHub(freshUser("gated")));
    const restricted = { ...env, ALLOWED_EMAILS: "only@example.test" };
    const response = await route(
      new Request(`${Origin}/v2/auth/email/code`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Origin, "CF-Connecting-IP": freshIp() },
        body: JSON.stringify({ pending: pending.pending, email: freshEmail(), purpose: "bind" }),
      }),
      restricted,
    );
    expect(response.status).toBe(403);
  });

  it("ties the binding to its flow and its browser", async () => {
    const user = freshUser("webbind");
    const github = mockGitHub(user);
    restore = github.restore;
    const start = await startBrowser("/after");
    const { state } = await githubLeg(start.flow, start.cookie);
    const callback = await relay(`/v1/auth/callback?code=gh&state=${encodeURIComponent(state)}`, {
      headers: { Cookie: start.cookie! },
    });
    const { pending } = pendingOf(callback);
    const email = freshEmail();
    // Another browser cannot use the binding.
    const elsewhere = await pagePost("/v2/auth/email/code", { pending, email, purpose: "bind" });
    expect(elsewhere.status).toBe(400);
    expect((await pagePost("/v2/auth/email/code", { pending, email, purpose: "bind" }, start.cookie, freshIp())).status).toBe(200);
    const done = await pagePost("/v2/auth/github/bind", { pending, email, code: lastCode(email) }, start.cookie);
    expect(done.status).toBe(200);
    expect(await done.json()).toEqual({ redirect: "/after" });
    expect(done.headers.getSetCookie().some((c) => c.startsWith("__Host-es_session="))).toBe(true);
    // Spent with its flow.
    const again = await pagePost("/v2/auth/github/bind", { pending, email, code: "123456" }, start.cookie);
    expect(again.status).toBe(400);
    expect(await again.json()).toEqual({ error: "flow_expired" });
  });

  it("refuses a bind code for another purpose", async () => {
    const pending = pendingOf(await viaGitHub(freshUser("mixed")));
    const email = freshEmail();
    const { flow } = await accountFlow();
    // A sign-up code is not a binding code.
    await pagePost("/v2/auth/email/code", { flow, email, purpose: "signup" }, null, freshIp());
    const response = await pagePost("/v2/auth/github/bind", { pending: pending.pending, email, code: lastCode(email) });
    expect(response.status).toBe(400);
    // And "bind" needs a pending GitHub identity.
    expect((await pagePost("/v2/auth/email/code", { flow, email, purpose: "bind" }, null, freshIp())).status).toBe(400);
  });
});
