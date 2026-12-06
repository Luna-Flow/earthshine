import { applyD1Migrations } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";

describe("0004_email_accounts", () => {
  it("rebuilds users without cascading into sessions, devices or push subscriptions", async () => {
    const db = env.MIGRATION_DB;
    const before = env.TEST_MIGRATIONS.filter((m) => m.name < "0004");
    const rest = env.TEST_MIGRATIONS.filter((m) => m.name >= "0004");
    expect(rest[0]!.name).toMatch(/^0004_/);
    await applyD1Migrations(db, before, "migrations_test");
    const now = Date.now();
    await db.batch([
      db.prepare(
        "INSERT INTO users (id, github_id, login, avatar_url, created_at, updated_at) VALUES ('u_old', 42, 'octo', 'https://a/42', 1, 2)",
      ),
      db.prepare("INSERT INTO sessions VALUES ('sh1', 'u_old', 1, ?)").bind(now + 1e9),
      db.prepare("INSERT INTO auth_codes VALUES ('ch1', 'u_old', 'chal', ?)").bind(now + 1e9),
      db.prepare("INSERT INTO devices VALUES ('d_1', 'u_old', 'th1', 'Mac', 'mac', 1)"),
      db.prepare("INSERT INTO connect_tickets VALUES ('tk1', 'd_1', 'u_old', ?)").bind(now + 1e9),
      db.prepare("INSERT INTO push_subscriptions VALUES ('https://push/1', 'u_old', 'sh1', 'p', 'a', 'en', 1)"),
    ]);
    await applyD1Migrations(db, rest, "migrations_test");

    const user = await db.prepare("SELECT * FROM users WHERE id = 'u_old'").first();
    expect(user).toEqual({
      id: "u_old",
      github_id: 42,
      email: null,
      password_hash: null,
      email_verified_at: null,
      login: "octo",
      avatar_url: "https://a/42",
      created_at: 1,
      updated_at: 2,
    });
    for (const table of ["sessions", "auth_codes", "devices", "connect_tickets", "push_subscriptions"]) {
      const row = await db.prepare(`SELECT COUNT(*) AS n FROM ${table}`).first<{ n: number }>();
      expect(row!.n, table).toBe(1);
    }
    // The foreign keys name the final tables again and still cascade.
    const fks = await db.prepare("SELECT \"table\" FROM pragma_foreign_key_list('push_subscriptions')").all<{ table: string }>();
    expect(fks.results.map((r) => r.table).sort()).toEqual(["sessions", "users"]);
    const schema = await db.prepare("SELECT group_concat(sql, ';') AS s FROM sqlite_schema").first<{ s: string }>();
    expect(schema!.s).not.toMatch(/_new\b/);
    // An e-mail-only user needs no GitHub id.
    await db
      .prepare(
        "INSERT INTO users (id, email, login, avatar_url, created_at, updated_at) VALUES ('u_mail', 'a@b.test', 'a', '', 1, 1)",
      )
      .run();
    await db.prepare("DELETE FROM users WHERE id = 'u_old'").run();
    for (const table of ["sessions", "auth_codes", "devices", "connect_tickets", "push_subscriptions"]) {
      const row = await db.prepare(`SELECT COUNT(*) AS n FROM ${table}`).first<{ n: number }>();
      expect(row!.n, table).toBe(0);
    }
  });
});
