import { cloudflareTest, readD1Migrations } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

export default defineConfig(async () => {
  const migrations = await readD1Migrations("./migrations");
  return {
    plugins: [
      cloudflareTest({
        wrangler: { configPath: "./wrangler.jsonc" },
        miniflare: {
          // A second, empty database: test/migrations.test.ts replays the
          // migrations onto it step by step.
          d1Databases: ["MIGRATION_DB"],
          bindings: {
            TEST_MIGRATIONS: migrations,
            PUBLIC_ORIGIN: "https://relay.test",
            GITHUB_CLIENT_ID: "test-client-id",
            GITHUB_CLIENT_SECRET: "test-client-secret",
            // A throwaway key pair for the tests only.
            VAPID_PUBLIC_KEY:
              "BLULPGBH44uqPqNbNI89c3fEjT5sFMsdF5gUBv4D6g3E_PZTvb84L_S95Dokp-g89sttyx-aR_Jy4-10oPDYgtg",
            VAPID_PRIVATE_KEY: "YuKOaMOdWR8VkK7qwBYCm_Gcq1hdlZVzT7IQx2Y1pOc",
            PASSWORD_PEPPER: "test-pepper",
            // Tests replace the mail sender (test/mail.ts); nothing is sent.
            RESEND_API_KEY: "re_test",
            MAIL_FROM: "Earthshine <noreply@relay.test>",
          },
        },
      }),
    ],
    test: { setupFiles: ["./test/setup.ts"] },
  };
});
