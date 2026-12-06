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

// The steps. Email first: `start` asks for the address, then `password`
// offers the password with codes as the way out. `code`, `signup`, `reset`
// and `bind` follow a mailed code. The relay answers a code request the same
// whether or not the address has an account, so the page never branches on it.
type Mode = "start" | "password" | "code" | "signup" | "reset" | "bind" | "expired";

const params = new URLSearchParams(location.search);
const fragment = new URLSearchParams(location.hash.slice(1));
const flow = params.get("flow");
const pending = fragment.get("bind");
const githubLogin = fragment.get("login") ?? "GitHub";
const githubAvailable = document.body.dataset.github === "1";
const emailAvailable = document.body.dataset.email === "1";

const MinPasswordLength = 8;
/** How long a mailed code works (the relay's CodeTtlMs). */
const CodeTtlMs = 10 * 60 * 1000;
/** How long the page waits before it offers to send another code. */
const ResendAfterMs = 60 * 1000;

const state = {
  mode: (pending ? "bind" : flow ? "start" : "expired") as Mode,
  /** When the code this step asks for was requested; null before one was. */
  sentAt: null as number | null,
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


// ---------------------------------------------------------------------------
// Rendering

const app = document.getElementById("app")!;

type Message = { text: string; kind: "error" | "info" };

function go(mode: Mode, message?: Message) {
  state.mode = mode;
  state.sentAt = null;
  render(message);
}

function render(message?: Message) {
  app.replaceChildren(...view(message));
  app.querySelector<HTMLInputElement>("input:not([type=hidden])")?.focus();
  tick();
}

function view(message?: Message): Node[] {
  const status = el("p", { class: `status ${message?.kind ?? ""}`, role: message?.kind === "error" ? "alert" : "status" });
  if (message) status.textContent = message.text;
  if (state.mode === "expired") {
    return [el("h1", {}, Text.expiredHeading), el("p", {}, Text.expiredBody)];
  }
  if (!emailAvailable && state.mode !== "bind") {
    return [el("h1", {}, Text.startHeading), el("p", { class: "lead" }, Text.githubOnlyLead), status, githubButton()];
  }
  switch (state.mode) {
    case "start":
      return startView(status);
    case "password":
      return passwordView(status);
    case "code":
      return codeView(status);
    case "signup":
      return signUpView(status);
    case "reset":
      return resetView(status);
    case "bind":
      return state.sentAt === null ? bindStartView(status) : bindCodeView(status);
  }
}

function githubButton(): Node {
  if (!githubAvailable || !flow) return el("div");
  return el(
    "a",
    { class: "button secondary", href: `/v2/auth/signin/github?flow=${encodeURIComponent(flow)}` },
    el("span", { class: "github-mark", "aria-hidden": "true" }),
    Text.continueWithGitHub,
  );
}

function form(fields: Node[], submitLabel: string, onSubmit: (data: FormData) => Promise<void>): HTMLFormElement {
  const submit = el("button", { type: "submit", class: "button primary" }, submitLabel);
  const node = el("form", { novalidate: "" }, ...fields, submit);
  node.addEventListener("submit", async (event) => {
    event.preventDefault();
    if (state.busy) return;
    state.busy = true;
    submit.setAttribute("aria-busy", "true");
    try {
      await onSubmit(new FormData(node));
    } finally {
      state.busy = false;
      submit.removeAttribute("aria-busy");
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

function readCode(status: HTMLElement, data: FormData): string | null {
  const code = String(data.get("code") ?? "");
  if (!/^[0-9]{6}$/.test(code)) {
    show(status, Text.enterCode, "error");
    return null;
  }
  return code;
}

/**
 * Mail a code for `purpose` and move to the step `mode` that asks for it;
 * when already there (a resend), stay and say so.
 */
async function mailCode(status: HTMLElement, purpose: string, mode: Mode): Promise<void> {
  show(status, Text.working, "info");
  const answer = await post("/v2/auth/email/code", { email: state.email, purpose });
  if (!answer.ok) return fail(status, answer.error);
  const resent = state.mode === mode && state.sentAt !== null;
  state.mode = mode;
  state.sentAt = Date.now();
  render(resent ? { text: Text.codeResent, kind: "info" } : undefined);
}

/** `mailCode` from a button outside a form, one request at a time. */
async function sendCode(status: HTMLElement, purpose: string, mode: Mode): Promise<void> {
  if (state.busy) return;
  state.busy = true;
  try {
    await mailCode(status, purpose, mode);
  } finally {
    state.busy = false;
  }
}

/** The code field: digits only, and a code step with nothing else to fill sends itself once six are in. */
function codeField(autoSubmit: boolean): HTMLLabelElement {
  const node = input("code", "text", "one-time-code");
  node.className = "code";
  node.inputMode = "numeric";
  node.maxLength = 6;
  node.placeholder = "000000";
  node.addEventListener("input", () => {
    const digits = node.value.replace(/\D/g, "").slice(0, 6);
    if (digits !== node.value) node.value = digits;
    if (autoSubmit && digits.length === 6) node.form?.requestSubmit();
  });
  return field(Text.code, node);
}

/** The line under the code: how long it still works, kept current by `tick`. */
function timer(): HTMLParagraphElement {
  return el("p", { class: "timer", "data-timer": "", "aria-live": "off" });
}

/** The way to another code: a button once the wait is over, kept current by `tick`. */
function resendSlot(status: HTMLElement, purpose: string, mode: Mode): HTMLElement {
  const slot = el("span", { "data-resend": "" });
  const button = el("button", { type: "button", class: "link" }, Text.resend);
  button.addEventListener("click", () => void sendCode(status, purpose, mode));
  const wait = el("span", { class: "quiet" });
  slot.append(button, wait);
  return slot;
}

function clock(ms: number): string {
  const seconds = Math.max(0, Math.ceil(ms / 1000));
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
}

/** Bring every timer and resend slot on the page up to date. */
function tick() {
  if (state.sentAt === null) return;
  const elapsed = Date.now() - state.sentAt;
  for (const node of app.querySelectorAll<HTMLElement>("[data-timer]")) {
    const left = CodeTtlMs - elapsed;
    node.classList.toggle("expired", left <= 0);
    node.textContent = left > 0 ? Text.expiresIn(clock(left)) : Text.expired;
  }
  for (const slot of app.querySelectorAll<HTMLElement>("[data-resend]")) {
    const wait = ResendAfterMs - elapsed;
    const [button, note] = [slot.firstElementChild as HTMLElement, slot.lastElementChild as HTMLElement];
    button.hidden = wait > 0;
    note.hidden = wait <= 0;
    note.textContent = wait > 0 ? Text.resendIn(clock(wait)) : "";
  }
}

setInterval(tick, 1000);

function lead(parts: readonly [string, string]): HTMLParagraphElement {
  return el("p", { class: "lead" }, parts[0], el("strong", {}, state.email), parts[1]);
}

function links(...items: (Node | null)[]): HTMLElement {
  return el("nav", { class: "links" }, ...items);
}

function linkButton(label: string, onClick: () => void): HTMLButtonElement {
  const button = el("button", { type: "button", class: "link" }, label);
  button.addEventListener("click", onClick);
  return button;
}

const changeEmail = () => linkButton(Text.change, () => go("start"));

// ---------------------------------------------------------------------------
// Views

function startView(status: HTMLElement): Node[] {
  const github = githubButton();
  return [
    el("h1", {}, Text.startHeading),
    el("p", { class: "lead" }, Text.startLead),
    form([field(Text.email, input("email", "email", "username", state.email)), status], Text.continue, async (data) => {
      if (readEmail(status, data)) go("password");
    }),
    github.childNodes.length ? el("div", { class: "divider" }, el("span", {}, Text.or)) : null,
    github,
  ].filter(Boolean) as Node[];
}

function passwordView(status: HTMLElement): Node[] {
  const codeButton = el("button", { type: "button", class: "button secondary" }, Text.emailCode);
  codeButton.addEventListener("click", () => void sendCode(status, "signin", "code"));
  return [
    el("h1", {}, Text.passwordHeading),
    lead(Text.signedInAs),
    form(
      [
        // The address rides along hidden so password managers pair it with the password.
        el("input", { type: "email", name: "email", autocomplete: "username", value: state.email, hidden: "" }),
        field(Text.password, input("password", "password", "current-password")),
        status,
      ],
      Text.signIn,
      async (data) => {
        const password = String(data.get("password") ?? "");
        if (!password) return show(status, Text.enterPassword, "error");
        show(status, Text.hashing, "info");
        settle(status, await post("/v2/auth/email/password", { email: state.email, password: await passwordHash(state.email, password) }));
      },
    ),
    el("div", { class: "stack" }, codeButton),
    links(
      linkButton(Text.toReset, () => void sendCode(status, "reset", "reset")),
      linkButton(Text.toSignUp, () => void sendCode(status, "signup", "signup")),
      changeEmail(),
    ),
  ];
}

function codeView(status: HTMLElement): Node[] {
  return [
    el("h1", {}, Text.codeHeading),
    lead(Text.codeLead),
    form([codeField(true), timer(), status], Text.signIn, async (data) => {
      const code = readCode(status, data);
      if (code) settle(status, await post("/v2/auth/email/signin", { email: state.email, code }));
    }),
    links(resendSlot(status, "signin", "code"), linkButton(Text.toPassword, () => go("password")), changeEmail()),
  ];
}

function newPasswordForm(status: HTMLElement, passwordLabel: string, submitLabel: string, path: string): HTMLFormElement {
  return form(
    [
      codeField(false),
      timer(),
      el("input", { type: "email", name: "email", autocomplete: "username", value: state.email, hidden: "" }),
      field(passwordLabel, input("password", "password", "new-password")),
      field(Text.confirmPassword, input("confirm", "password", "new-password")),
      status,
    ],
    submitLabel,
    async (data) => {
      const code = readCode(status, data);
      if (!code) return;
      const password = await readNewPassword(status, data, state.email);
      if (password) settle(status, await post(path, { email: state.email, code, password }));
    },
  );
}

function signUpView(status: HTMLElement): Node[] {
  return [
    el("h1", {}, Text.signUpHeading),
    lead(Text.codeLead),
    newPasswordForm(status, Text.password, Text.createAccount, "/v2/auth/email/signup"),
    links(resendSlot(status, "signup", "signup"), changeEmail()),
  ];
}

function resetView(status: HTMLElement): Node[] {
  return [
    el("h1", {}, Text.resetHeading),
    lead(Text.codeLead),
    newPasswordForm(status, Text.newPassword, Text.resetPassword, "/v2/auth/email/reset"),
    links(resendSlot(status, "reset", "reset"), linkButton(Text.toPassword, () => go("password"))),
  ];
}

function bindStartView(status: HTMLElement): Node[] {
  return [
    el("h1", {}, Text.bindHeading),
    el("p", { class: "lead" }, Text.bindIntro(githubLogin)),
    form([field(Text.email, input("email", "email", "email", state.email)), status], Text.continue, async (data) => {
      if (readEmail(status, data)) await mailCode(status, "bind", "bind");
    }),
  ];
}

function bindCodeView(status: HTMLElement): Node[] {
  return [
    el("h1", {}, Text.codeHeading),
    lead(Text.codeLead),
    form([codeField(true), timer(), status], Text.continue, async (data) => {
      const code = readCode(status, data);
      if (code) settle(status, await post("/v2/auth/github/bind", { email: state.email, code }));
    }),
    links(resendSlot(status, "bind", "bind"), linkButton(Text.change, () => go("bind"))),
  ];
}

render();
