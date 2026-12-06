type RelayEnv = import("../src/env").Env;
type RelayTestMigrations = import("cloudflare:test").D1Migration[];

declare namespace Cloudflare {
  interface Env extends RelayEnv {
    TEST_MIGRATIONS: RelayTestMigrations;
    MIGRATION_DB: D1Database;
  }
}
