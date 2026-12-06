import type { MailMessage } from "../src/mail";

/** Messages the relay "sent" in tests (test/setup.ts installs the fake sender). */
export const outbox: { messages: MailMessage[]; failNext: boolean } = { messages: [], failNext: false };

export function mailTo(email: string): MailMessage[] {
  return outbox.messages.filter((m) => m.to === email);
}

/** The six-digit code of the latest message to `email`. */
export function lastCode(email: string): string {
  const message = mailTo(email).at(-1);
  const code = message && /\b(\d{6})\b/.exec(message.text)?.[1];
  if (!code) throw new Error(`no code was mailed to ${email}`);
  return code;
}
