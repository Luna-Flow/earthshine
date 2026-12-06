import { applyD1Migrations } from "cloudflare:test";
import { env } from "cloudflare:workers";

await applyD1Migrations(env.DB, env.TEST_MIGRATIONS);
import { outbox } from "./mail";
import { setMailSenderOverride } from "../src/mail";

// No test sends real mail: every message lands in the shared outbox.
setMailSenderOverride({
  async send(message) {
    if (outbox.failNext) {
      outbox.failNext = false;
      throw new Error("mail provider down");
    }
    outbox.messages.push(message);
  },
});
