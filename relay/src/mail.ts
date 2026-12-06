// Sign-in mail: a small sender interface, its Resend implementation and the
// messages the relay sends.

import type { Env } from "./env";

export interface MailMessage {
  to: string;
  subject: string;
  /** The plain-text body, for clients that show no HTML. */
  text: string;
  /** The same message as an HTML page (see `layout`). */
  html: string;
}

export interface MailSender {
  send(message: MailMessage): Promise<void>;
}

/** Sends through Resend's HTTP API (https://resend.com/docs/api-reference/emails/send-email). */
export class ResendSender implements MailSender {
  constructor(
    private readonly apiKey: string,
    private readonly from: string,
  ) {}

  async send(message: MailMessage): Promise<void> {
    const response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: { Authorization: `Bearer ${this.apiKey}`, "Content-Type": "application/json" },
      body: JSON.stringify({ from: this.from, to: [message.to], subject: message.subject, text: message.text, html: message.html }),
    });
    if (!response.ok) {
      throw new Error(`Resend answered ${response.status}: ${(await response.text().catch(() => "")).slice(0, 200)}`);
    }
  }
}

/**
 * Tests replace the sender here. The slot lives on `globalThis` so the test
 * module and the Worker share it even if each loads its own copy of this file.
 */
const overrideSlot = "__earthshineMailSender";

export function setMailSenderOverride(sender: MailSender | null): void {
  (globalThis as Record<string, unknown>)[overrideSlot] = sender ?? undefined;
}

/** The configured sender, or null when this relay sends no mail. */
export function mailSender(env: Env): MailSender | null {
  const override = (globalThis as Record<string, unknown>)[overrideSlot] as MailSender | undefined;
  if (!env.RESEND_API_KEY || !env.MAIL_FROM) return null;
  return override ?? new ResendSender(env.RESEND_API_KEY, env.MAIL_FROM);
}

export type CodePurpose = "signup" | "signin" | "reset" | "bind";

/** What a code is for, as the mail's heading. */
const purposeHeading: Record<CodePurpose, string> = {
  signup: "Create your Earthshine account",
  signin: "Sign in to Earthshine",
  reset: "Reset your Earthshine password",
  bind: "Link this address to Earthshine",
};

/** Where and when a code was asked for, as the mail shows it. */
export interface CodeContext {
  /**
   * The relay's origin: the mail loads its header image and fonts from it,
   * and names its host in the footer so the reader can tell it from a lookalike.
   */
  origin: string;
  /** When the code stops working (ms since the epoch). */
  expiresAt: number;
  /** The asker's IANA time zone, if known; the expiry is shown in it, else in UTC. */
  timeZone?: string;
}

/** `16:42`, or `16:42 UTC` when the zone is unknown or invalid. */
export function expiryTime(at: number, timeZone?: string): string {
  const format = (zone: string) =>
    new Intl.DateTimeFormat("en-GB", { hour: "2-digit", minute: "2-digit", hourCycle: "h23", timeZone: zone }).format(at);
  if (timeZone) {
    try {
      return format(timeZone);
    } catch {
      // An unknown zone name: fall through to UTC.
    }
  }
  return `${format("UTC")} UTC`;
}

export function codeMail(to: string, purpose: CodePurpose, code: string, context: CodeContext): MailMessage {
  const heading = purposeHeading[purpose];
  const validity = `Valid until ${expiryTime(context.expiresAt, context.timeZone)}, for one use.`;
  const caution = "Earthshine never asks you for this code.";
  const footer = `Someone entered this address on ${new URL(context.origin).host}. If it wasn't you, ignore this message.`;
  return {
    to,
    subject: `${code} is your Earthshine code`,
    text: `${heading}\n\nYour code: ${code}\n\n${validity} ${caution}\n\n${footer}\n`,
    html: layout(context.origin, {
      preheader: `${code} is your Earthshine code`,
      heading,
      body: codeBlock(code) + paragraph(`${validity} ${caution}`),
      footer,
    }),
  };
}

export function alreadyRegisteredMail(to: string, origin: string): MailMessage {
  const lines = [
    "This address already has an Earthshine account.",
    'Sign in instead. If you forgot your password, choose "Forgot password?" on the sign-in page.',
  ];
  const footer = `Someone tried to create an account with this address on ${new URL(origin).host}. If it wasn't you, ignore this message.`;
  return {
    to,
    subject: "You already have an Earthshine account",
    text: `${lines[0]}\n\n${lines[1]}\n\n${footer}\n`,
    html: layout(origin, {
      preheader: "Sign in instead of creating a new account.",
      heading: "You already have an account",
      body: paragraph(lines[0]!) + paragraph(lines[1]!),
      footer,
    }),
  };
}

// The HTML mail wears the Desktop app's paper and ink
// (desktop/styles/palette-*.css): ink straight on the paper, no card;
// serif headings over a sans body, and the one magenta accent on the only
// thing the reader acts on, the code. Mail clients run no scripts and drop
// most CSS, so the layout is tables with inline styles in the light palette;
// the <style> block switches to the night palette and loads the app's fonts
// where a client reads it. The mark and wordmark are a PNG from the relay
// (src/mailassets.ts): Gmail, Outlook and 163 drop inline SVG.

const Light = {
  page: "#fbfaf7",
  ink: "#1d1b18",
  secondary: "#45413b",
  muted: "#6b665e",
  border: "#e4e0d8",
  accent: "#9e1084",
  accentSoft: "#f7eaf4",
  accentBorder: "#ebc8e3",
};

const Dark = {
  page: "#151418",
  ink: "#ece9f0",
  secondary: "#b4afba",
  muted: "#9a95a1",
  border: "#2d2a33",
  accent: "#e98ad6",
  accentSoft: "#2e1a2b",
  accentBorder: "#4d2a47",
};

const Sans = `'IBM Plex Sans',-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif`;
const Serif = `'Source Serif 4','Source Serif Pro','Iowan Old Style','Palatino Linotype',Palatino,Georgia,serif`;
const Mono = `ui-monospace,SFMono-Regular,Menlo,Consolas,'Liberation Mono',monospace`;

const DarkStyle =
  `:root{color-scheme:light dark;supported-color-schemes:light dark}` +
  `@media (prefers-color-scheme:dark){` +
  `.es-page{background:${Dark.page}!important}` +
  `.es-ink{color:${Dark.ink}!important}` +
  `.es-secondary{color:${Dark.secondary}!important}` +
  `.es-muted{color:${Dark.muted}!important}` +
  `.es-brand-light{display:none!important}` +
  `.es-brand-dark{display:block!important}` +
  `.es-code{background:${Dark.accentSoft}!important;color:${Dark.accent}!important}}`;

/** The app's sans and serif, for the clients that load web fonts. */
function fontFaces(origin: string): string {
  return (
    `@font-face{font-family:'IBM Plex Sans';font-weight:100 700;src:url(${origin}/v2/mail/fonts/sans.woff2) format('woff2')}` +
    `@font-face{font-family:'Source Serif 4';font-weight:200 900;src:url(${origin}/v2/mail/fonts/serif.woff2) format('woff2')}`
  );
}

/**
 * The mark and the wordmark (brand/lockup-*.png, 3x), in the light scheme;
 * the dark one replaces it where the client reads the night palette. Where
 * images are blocked, the alt text names the sender.
 */
function brandHeader(origin: string): string {
  const image = (scheme: "light" | "dark", shown: boolean) =>
    `<img class="es-brand-${scheme}" src="${origin}/v2/mail/brand-${scheme}.png" width="236" height="36" alt="Earthshine" ` +
    `style="display:${shown ? "block" : "none"};${shown ? "" : "mso-hide:all;"}width:236px;height:36px;border:0;outline:none;` +
    `font-family:${Sans};font-size:18px;font-weight:600;color:${Light.ink}">`;
  return image("light", true) + image("dark", false);
}

function escapeHtml(text: string): string {
  return text.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
}

function paragraph(text: string): string {
  return (
    `<p class="es-secondary" style="margin:0 0 14px;font-family:${Sans};font-size:15px;line-height:1.6;color:${Light.secondary}">` +
    `${escapeHtml(text)}</p>`
  );
}

/**
 * The code, large and spaced, in a box that one tap or click selects whole
 * (`user-select: all`): mail clients run no script, so a copy button cannot
 * work there.
 */
function codeBlock(code: string): string {
  return (
    `<div class="es-code" style="display:inline-block;margin:4px 0 18px;padding:18px 18px 18px 32px;border-radius:14px;` +
    `background:${Light.accentSoft};color:${Light.accent};font-family:${Mono};font-size:40px;font-weight:600;` +
    `letter-spacing:14px;line-height:1;-webkit-user-select:all;user-select:all;cursor:text">` +
    `${escapeHtml(code)}</div>`
  );
}

function layout(origin: string, parts: { preheader: string; heading: string; body: string; footer: string }): string {
  return (
    `<!doctype html><html lang="en"><head><meta charset="utf-8">` +
    `<meta name="viewport" content="width=device-width,initial-scale=1">` +
    `<meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark">` +
    `<title>${escapeHtml(parts.heading)}</title><style>${fontFaces(origin)}${DarkStyle}</style></head>` +
    `<body class="es-page" style="margin:0;padding:0;background:${Light.page}">` +
    // The line inbox lists show after the subject; hidden in the message.
    `<div style="display:none;max-height:0;overflow:hidden;opacity:0">${escapeHtml(parts.preheader)}</div>` +
    `<table role="presentation" class="es-page" width="100%" cellpadding="0" cellspacing="0" border="0" ` +
    `style="background:${Light.page}"><tr><td align="center" style="padding:40px 16px">` +
    `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:460px">` +
    // The mark and the name, with no rule under them.
    `<tr><td style="padding:28px 28px 0">${brandHeader(origin)}</td></tr>` +
    `<tr><td style="padding:24px 28px 12px">` +
    `<h1 class="es-ink" style="margin:0 0 16px;font-family:${Serif};font-size:22px;font-weight:600;line-height:1.3;` +
    `letter-spacing:-.01em;color:${Light.ink}">${escapeHtml(parts.heading)}</h1>` +
    parts.body +
    `<p class="es-muted" style="margin:28px 0 0;font-family:${Sans};font-size:12px;line-height:1.5;color:${Light.muted}">` +
    `${escapeHtml(parts.footer)}</p>` +
    `</td></tr></table></td></tr></table></body></html>`
  );
}
