// The relay's sign-in page (served at /v2/auth/signin, bundled by
// scripts/build-signin.mjs). Every method ends in the same place: the relay
// answers `{redirect}` and the page follows it, to the native client's
// loopback or app address with an `ac_` code, or back into the browser
// console with the session cookie set.
//
// Passwords never leave the browser. The page sends Argon2id(password,
// "earthshine-v1:" + normalized email), m = 64 MiB, t = 3, p = 1, 32 bytes,
// as base64url; the relay stores an HMAC of that.

import { argon2id } from "hash-wasm";
import { Text } from "./strings";

type Mode = "password" | "code" | "signup" | "reset" | "bind" | "expired";

const params = new URLSearchParams(location.search);
const fragment = new URLSearchParams(location.hash.slice(1));
const flow = params.get("flow");
const pending = fragment.get("bind");
const githubLogin = fragment.get("login") ?? "GitHub";
const githubAvailable = document.body.dataset.github === "1";
const emailAvailable = document.body.dataset.email === "1";

const MinPasswordLength = 8;

const state = {
  mode: (pending ? "bind" : flow ? "password" : "expired") as Mode,
  /** Whether a code was requested in this mode; the form then asks for it. */
  codeSent: false,
  email: "",
  busy: false,
};

// ---------------------------------------------------------------------------
// Helpers

function normalizeEmail(raw: string): string {
  return raw.trim().toLowerCase();
}

function validEmail(email: string): boolean {
  return email.length <= 254 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email);
}

function b64url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function passwordHash(email: string, password: string): Promise<string> {
  const out = await argon2id({
    password,
    salt: new TextEncoder().encode("earthshine-v1:" + normalizeEmail(email)),
    parallelism: 1,
    iterations: 3,
    memorySize: 65536,
    hashLength: 32,
    outputType: "binary",
  });
  return b64url(out);
}

type Answer = { ok: true; redirect?: string } | { ok: false; error: string };

async function post(path: string, body: Record<string, unknown>): Promise<Answer> {
  let response: Response;
  try {
    response = await fetch(path, {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(pending ? { ...body, pending } : { ...body, flow }),
    });
  } catch {
    return { ok: false, error: "network" };
  }
  const data = (await response.json().catch(() => ({}))) as { error?: string; redirect?: string };
  if (!response.ok) return { ok: false, error: data.error ?? "unknown" };
  return { ok: true, redirect: data.redirect };
}

function el<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  props: Partial<Record<string, string>> = {},
  ...children: (Node | string | null)[]
): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) if (value !== undefined) node.setAttribute(key, value);
  for (const child of children) if (child !== null) node.append(child);
  return node;
}

function field(label: string, input: HTMLInputElement): HTMLLabelElement {
  return el("label", { class: "field" }, el("span", {}, label), input);
}

function input(name: string, type: string, autocomplete: string, value = ""): HTMLInputElement {
  const node = el("input", { name, type, autocomplete, required: "" });
  node.value = value;
  return node;
}

function linkButton(label: string, onClick: () => void): HTMLButtonElement {
  const button = el("button", { type: "button", class: "link" }, label);
  button.addEventListener("click", onClick);
  return button;
}

// ---------------------------------------------------------------------------
// Rendering

const app = document.getElementById("app")!;

function go(mode: Mode) {
  state.mode = mode;
  state.codeSent = false;
  render();
}

function render(message?: { text: string; kind: "error" | "info" }) {
  app.replaceChildren(...view(message));
  app.querySelector<HTMLInputElement>("input:not([type=hidden])")?.focus();
}

function view(message?: { text: string; kind: "error" | "info" }): Node[] {
  const status = el("p", { class: `status ${message?.kind ?? ""}`, role: message?.kind === "error" ? "alert" : "status" });
  if (message) status.textContent = message.text;
  if (state.mode === "expired") {
    return [el("h1", {}, Text.expiredHeading), el("p", {}, Text.expiredBody)];
  }
  if (!emailAvailable && state.mode !== "bind") {
    return [el("h1", {}, Text.signInHeading), status, githubSection(false)].filter(Boolean) as Node[];
  }
  switch (state.mode) {
    case "password":
      return passwordView(status);
    case "code":
      return codeView(status);
    case "signup":
      return signUpView(status);
    case "reset":
      return resetView(status);
    case "bind":
      return bindView(status);
  }
}

function githubSection(divider: boolean): Node {
  const wrap = el("div", { class: "github" });
  if (!githubAvailable || !flow) return wrap;
  if (divider) wrap.append(el("div", { class: "divider" }, el("span", {}, Text.or)));
  wrap.append(
    el(
      "a",
      { class: "button secondary", href: `/v2/auth/signin/github?flow=${encodeURIComponent(flow)}` },
      el("span", { class: "github-mark", "aria-hidden": "true" }),
      Text.continueWithGitHub,
    ),
  );
  return wrap;
}

function form(fields: Node[], submitLabel: string, onSubmit: (data: FormData) => Promise<void>): HTMLFormElement {
  const submit = el("button", { type: "submit", class: "button primary" }, submitLabel);
  const node = el("form", { novalidate: "" }, ...fields, submit);
  node.addEventListener("submit", async (event) => {
    event.preventDefault();
    if (state.busy) return;
    state.busy = true;
    submit.disabled = true;
    try {
      await onSubmit(new FormData(node));
    } finally {
      state.busy = false;
      submit.disabled = false;
    }
  });
  return node;
}

function show(status: HTMLElement, text: string, kind: "error" | "info") {
  status.className = `status ${kind}`;
  status.setAttribute("role", kind === "error" ? "alert" : "status");
  status.textContent = text;
}

function fail(status: HTMLElement, code: string) {
  show(status, Text.errors[code] ?? Text.errors.unknown!, "error");
}

/** Follow a finished sign-in; otherwise show the failure. */
function settle(status: HTMLElement, answer: Answer): boolean {
  if (!answer.ok) {
    fail(status, answer.error);
    return false;
  }
  if (answer.redirect) {
    show(status, Text.redirecting, "info");
    location.assign(answer.redirect);
  }
  return true;
}

function readEmail(status: HTMLElement, data: FormData): string | null {
  const email = normalizeEmail(String(data.get("email") ?? ""));
  if (!validEmail(email)) {
    show(status, Text.invalidEmail, "error");
    return null;
  }
  state.email = email;
  return email;
}

/** A new password from `password` and `confirm`, hashed; null (with the reason shown) when unusable. */
async function readNewPassword(status: HTMLElement, data: FormData, email: string): Promise<string | null> {
  const password = String(data.get("password") ?? "");
  if (password.length < MinPasswordLength) {
    show(status, Text.passwordTooShort, "error");
    return null;
  }
  if (password !== String(data.get("confirm") ?? "")) {
    show(status, Text.passwordsDiffer, "error");
    return null;
  }
  show(status, Text.hashing, "info");
  return passwordHash(email, password);
}

async function requestCode(status: HTMLElement, email: string, purpose: string): Promise<void> {
  show(status, Text.working, "info");
  const answer = await post("/v2/auth/email/code", { email, purpose });
  if (!answer.ok) return fail(status, answer.error);
  state.codeSent = true;
  render({ text: Text.codeSent(email), kind: "info" });
}

function codeInput(): HTMLInputElement {
  const node = input("code", "text", "one-time-code");
  node.inputMode = "numeric";
  node.pattern = "[0-9]{6}";
  node.maxLength = 6;
  return node;
}

function resend(status: HTMLElement, purpose: string): Node {
  return linkButton(Text.resendCode, () => void requestCode(status, state.email, purpose));
}

// ---------------------------------------------------------------------------
// Views

function passwordView(status: HTMLElement): Node[] {
  return [
    el("h1", {}, Text.signInHeading),
    form(
      [
        field(Text.email, input("email", "email", "username", state.email)),
        field(Text.password, input("password", "password", "current-password")),
        status,
      ],
      Text.signIn,
      async (data) => {
        const email = readEmail(status, data);
        if (!email) return;
        const password = String(data.get("password") ?? "");
        if (!password) return show(status, Text.errors.invalid_credentials!, "error");
        show(status, Text.hashing, "info");
        settle(status, await post("/v2/auth/email/password", { email, password: await passwordHash(email, password) }));
      },
    ),
    el(
      "nav",
      {},
      linkButton(Text.toReset, () => go("reset")),
      linkButton(Text.toCode, () => go("code")),
      linkButton(Text.toSignUp, () => go("signup")),
    ),
    githubSection(true),
  ];
}

function emailStep(status: HTMLElement, purpose: string): HTMLFormElement {
  return form([field(Text.email, input("email", "email", "email", state.email)), status], Text.sendCode, async (data) => {
    const email = readEmail(status, data);
    if (email) await requestCode(status, email, purpose);
  });
}

function codeView(status: HTMLElement): Node[] {
  const body = state.codeSent
    ? form([field(Text.code, codeInput()), status], Text.signIn, async (data) => {
        settle(status, await post("/v2/auth/email/signin", { email: state.email, code: String(data.get("code") ?? "") }));
      })
    : emailStep(status, "signin");
  return [
    el("h1", {}, Text.codeHeading),
    body,
    el("nav", {}, state.codeSent ? resend(status, "signin") : null, linkButton(Text.toPassword, () => go("password"))),
    githubSection(true),
  ];
}

function signUpView(status: HTMLElement): Node[] {
  const body = state.codeSent
    ? form(
        [
          field(Text.code, codeInput()),
          field(Text.password, input("password", "password", "new-password")),
          field(Text.confirmPassword, input("confirm", "password", "new-password")),
          status,
        ],
        Text.createAccount,
        async (data) => {
          const password = await readNewPassword(status, data, state.email);
          if (!password) return;
          settle(
            status,
            await post("/v2/auth/email/signup", { email: state.email, code: String(data.get("code") ?? ""), password }),
          );
        },
      )
    : emailStep(status, "signup");
  return [
    el("h1", {}, Text.signUpHeading),
    body,
    el("nav", {}, state.codeSent ? resend(status, "signup") : null, linkButton(Text.toSignIn, () => go("password"))),
    githubSection(true),
  ];
}

function resetView(status: HTMLElement): Node[] {
  const body = state.codeSent
    ? form(
        [
          field(Text.code, codeInput()),
          field(Text.newPassword, input("password", "password", "new-password")),
          field(Text.confirmPassword, input("confirm", "password", "new-password")),
          status,
        ],
        Text.resetPassword,
        async (data) => {
          const password = await readNewPassword(status, data, state.email);
          if (!password) return;
          settle(
            status,
            await post("/v2/auth/email/reset", { email: state.email, code: String(data.get("code") ?? ""), password }),
          );
        },
      )
    : emailStep(status, "reset");
  return [
    el("h1", {}, Text.resetHeading),
    body,
    el("nav", {}, state.codeSent ? resend(status, "reset") : null, linkButton(Text.toSignIn, () => go("password"))),
  ];
}

function bindView(status: HTMLElement): Node[] {
  const body = state.codeSent
    ? form([field(Text.code, codeInput()), status], Text.continue, async (data) => {
        settle(status, await post("/v2/auth/github/bind", { email: state.email, code: String(data.get("code") ?? "") }));
      })
    : emailStep(status, "bind");
  return [
    el("h1", {}, Text.bindHeading),
    el("p", { class: "intro" }, Text.bindIntro(githubLogin)),
    body,
    el("nav", {}, state.codeSent ? resend(status, "bind") : null),
  ];
}

render();
