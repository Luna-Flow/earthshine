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
  /** The relay's host, named in the footer so the reader can tell it from a lookalike. */
  host: string;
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
  const footer = `Someone entered this address on ${context.host}. If it wasn't you, ignore this message.`;
  return {
    to,
    subject: `${code} is your Earthshine code`,
    text: `${heading}\n\nYour code: ${code}\n\n${validity} ${caution}\n\n${footer}\n`,
    html: layout({
      preheader: `${code} is your Earthshine code`,
      heading,
      body: codeBlock(code) + paragraph(`${validity} ${caution}`),
      footer,
    }),
  };
}

export function alreadyRegisteredMail(to: string, host: string): MailMessage {
  const lines = [
    "This address already has an Earthshine account.",
    'Sign in instead. If you forgot your password, choose "Forgot password?" on the sign-in page.',
  ];
  const footer = `Someone tried to create an account with this address on ${host}. If it wasn't you, ignore this message.`;
  return {
    to,
    subject: "You already have an Earthshine account",
    text: `${lines[0]}\n\n${lines[1]}\n\n${footer}\n`,
    html: layout({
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
// thing the reader acts on, the code. The mark is inline SVG, so the mail
// loads nothing. Mail clients run no scripts and drop
// most CSS, so the layout is tables with inline styles in the light palette;
// the <style> block switches to the night palette where a client reads it.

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
  `.es-mark-ring{stroke:#f4f1ec!important}` +
  `.es-mark-moon{fill:#e98ad6!important}` +
  `.es-code{background:${Dark.accentSoft}!important;color:${Dark.accent}!important}}`;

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

/**
 * The app icon's mark without its tile (brand/mark-*.svg): the ring in the tile's ink on paper, in the icon's
 * own light colour at night. The moon is a deeper magenta on paper, where
 * the icon's pink would read faint.
 */
const Mark =
  `<svg xmlns="http://www.w3.org/2000/svg" width="36" height="36" viewBox="189 189 646 646" role="img" aria-label="">` +
  `<path class="es-mark-ring" d="M765.22 424.81 A267.82 267.82 0 1 1 599.19 258.78" fill="none" stroke="#121114" ` +
  `stroke-width="110.28"/><circle class="es-mark-moon" cx="701.05" cy="322.95" r="70.89" fill="#b5179e"/></svg>`;

/**
 * The EARTHSHINE wordmark in the tile's ink, drawn by brand/wordmark.py
 * (regenerate both together); the night palette recolours it through
 * `es-mark-ring`.
 */
const Wordmark =
  `<svg xmlns="http://www.w3.org/2000/svg" width="186" height="18" viewBox="0 -9 1216 118" role="img" aria-label="Earthshine">` +
  `<defs><clipPath id="es-wm0"><rect x="0" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm1"><rect x="124" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm2"><rect x="248" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm3"><rect x="372" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm4"><rect x="496" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm5"><rect x="620" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm6"><rect x="744" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm7"><rect x="868" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm8"><rect x="992" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm9"><rect x="1116" y="-9" width="100" height="118"/></clipPath></defs>` +
  `<g class="es-mark-ring" fill="none" stroke="#121114" stroke-width="18" stroke-linecap="round" stroke-miterlimit="20">` +
  `<path clip-path="url(#es-wm0)" d="M140 0L34 0A25 25 0 0 0 9 25L9 75A25 25 0 0 0 34 100L140 100 M9 50L140 50"/>` +
  `<path clip-path="url(#es-wm1)" d="M127.54 148.61L144.79 25.4A29.49 29.49 0 0 1 203.21 25.4L220.46 148.61 M141.35 50H181"/>` +
  `<path clip-path="url(#es-wm2)" d="M257 149L257 25A25 25 0 0 1 282 0L314 0 M314 0A25 25 0 0 1 314 50 M314 50L257 50 M314 50L353.48 145.99"/>` +
  `<path clip-path="url(#es-wm3)" d="M332 0L512 0 M422 0L422 149"/>` +
  `<path clip-path="url(#es-wm4)" d="M505 -40L505 149 M587 -40L587 149 M505 50L587 50"/>` +
  `<path clip-path="url(#es-wm5)" d="M760 0L654 0 M654 0A25 25 0 0 0 654 50 M654 50L686 50 M686 50A25 25 0 0 1 686 100 M686 100L580 100"/>` +
  `<path clip-path="url(#es-wm6)" d="M753 -40L753 149 M835 -40L835 149 M753 50L835 50"/>` +
  `<path clip-path="url(#es-wm7)" d="M828 0L1008 0 M828 100L1008 100 M918 0L918 100"/>` +
  `<path clip-path="url(#es-wm8)" d="M1001 149L1001 0L1083 100L1083 -40"/>` +
  `<path clip-path="url(#es-wm9)" d="M1256 0L1150 0A25 25 0 0 0 1125 25L1125 75A25 25 0 0 0 1150 100L1256 100 M1125 50L1256 50"/>` +
  `</g></svg>`;

function layout(parts: { preheader: string; heading: string; body: string; footer: string }): string {
  return (
    `<!doctype html><html lang="en"><head><meta charset="utf-8">` +
    `<meta name="viewport" content="width=device-width,initial-scale=1">` +
    `<meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark">` +
    `<title>${escapeHtml(parts.heading)}</title><style>${DarkStyle}</style></head>` +
    `<body class="es-page" style="margin:0;padding:0;background:${Light.page}">` +
    // The line inbox lists show after the subject; hidden in the message.
    `<div style="display:none;max-height:0;overflow:hidden;opacity:0">${escapeHtml(parts.preheader)}</div>` +
    `<table role="presentation" class="es-page" width="100%" cellpadding="0" cellspacing="0" border="0" ` +
    `style="background:${Light.page}"><tr><td align="center" style="padding:40px 16px">` +
    `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:460px">` +
    // The mark and the name, with no rule under them.
    `<tr><td style="padding:28px 28px 0">` +
    `<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>` +
    `<td style="padding-right:14px;vertical-align:middle">${Mark}</td>` +
    `<td style="vertical-align:middle;line-height:0">${Wordmark}</td></tr></table></td></tr>` +
    `<tr><td style="padding:24px 28px 12px">` +
    `<h1 class="es-ink" style="margin:0 0 16px;font-family:${Serif};font-size:22px;font-weight:600;line-height:1.3;` +
    `letter-spacing:-.01em;color:${Light.ink}">${escapeHtml(parts.heading)}</h1>` +
    parts.body +
    `<p class="es-muted" style="margin:28px 0 0;font-family:${Sans};font-size:12px;line-height:1.5;color:${Light.muted}">` +
    `${escapeHtml(parts.footer)}</p>` +
    `</td></tr></table></td></tr></table></body></html>`
  );
}
