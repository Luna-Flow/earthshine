// Sign-in mail: a small sender interface, its Resend implementation and the
// messages the relay sends.

import type { Env } from "./env";

export interface MailMessage {
  to: string;
  subject: string;
  text: string;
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
      body: JSON.stringify({ from: this.from, to: [message.to], subject: message.subject, text: message.text }),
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

const purposeLine: Record<CodePurpose, string> = {
  signup: "to create your Earthshine account",
  signin: "to sign in to Earthshine",
  reset: "to reset your Earthshine password",
  bind: "to link this address to your GitHub sign-in on Earthshine",
};

export function codeMail(to: string, purpose: CodePurpose, code: string): MailMessage {
  return {
    to,
    subject: `${code} is your Earthshine code`,
    text:
      `Your code ${purposeLine[purpose]} is:\n\n    ${code}\n\n` +
      "It expires in 10 minutes and works once. If you did not ask for it, ignore this message.\n",
  };
}

export function alreadyRegisteredMail(to: string): MailMessage {
  return {
    to,
    subject: "You already have an Earthshine account",
    text:
      "Someone asked to create an Earthshine account with this address, but it already has one.\n\n" +
      "Sign in instead. If you forgot your password, choose \"Forgot password?\" on the sign-in page.\n" +
      "If this was not you, ignore this message.\n",
  };
}
