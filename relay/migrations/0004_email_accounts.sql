-- E-mail accounts. A user now signs in with an e-mail address (password or
-- mailed code), with GitHub, or both, so `users.github_id` becomes nullable
-- and `users` gains the normalized (trimmed, lowercased) e-mail address and
-- the stored password hash.
--
-- SQLite cannot drop a NOT NULL constraint, so `users` is rebuilt. Dropping
-- a table runs an implicit DELETE that fires ON DELETE CASCADE, even with
-- deferred foreign keys, so the old `users` must not be dropped while any
-- table still references it. Every table that references `users` (and
-- `sessions` and `devices`, which are referenced in turn) is therefore copied
-- to a `*_new` table whose foreign keys name the other `*_new` tables; the
-- old tables are dropped from the leaves up, when nothing references them
-- any more; and the new tables are renamed into place. A rename rewrites the
-- foreign keys that name the renamed table, so the final schema references
-- `users`, `sessions` and `devices` again.

PRAGMA defer_foreign_keys = ON;

CREATE TABLE users_new (
  id TEXT PRIMARY KEY,
  -- NULL for an account made with an e-mail address alone.
  github_id INTEGER UNIQUE,
  -- Normalized address; NULL only for GitHub accounts from before e-mail
  -- accounts, which bind one at their next GitHub sign-in.
  email TEXT UNIQUE,
  -- base64url HMAC-SHA256(PASSWORD_PEPPER, client Argon2id hash); NULL when
  -- the account has no password (it signs in with GitHub or a mailed code).
  password_hash TEXT,
  email_verified_at INTEGER,
  -- For e-mail accounts: the local part of the address; avatar_url is "".
  login TEXT NOT NULL,
  avatar_url TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
INSERT INTO users_new (id, github_id, login, avatar_url, created_at, updated_at)
  SELECT id, github_id, login, avatar_url, created_at, updated_at FROM users;

CREATE TABLE sessions_new (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users_new(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL
);
INSERT INTO sessions_new SELECT token_hash, user_id, created_at, expires_at FROM sessions;

CREATE TABLE auth_codes_new (
  code_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users_new(id) ON DELETE CASCADE,
  code_challenge TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);
INSERT INTO auth_codes_new SELECT code_hash, user_id, code_challenge, expires_at FROM auth_codes;

CREATE TABLE devices_new (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users_new(id) ON DELETE CASCADE,
  token_hash TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  hostname TEXT,
  created_at INTEGER NOT NULL
);
INSERT INTO devices_new SELECT id, user_id, token_hash, name, hostname, created_at FROM devices;

CREATE TABLE connect_tickets_new (
  ticket_hash TEXT PRIMARY KEY,
  device_id TEXT NOT NULL REFERENCES devices_new(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users_new(id) ON DELETE CASCADE,
  expires_at INTEGER NOT NULL
);
INSERT INTO connect_tickets_new SELECT ticket_hash, device_id, user_id, expires_at FROM connect_tickets;

CREATE TABLE push_subscriptions_new (
  endpoint TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users_new(id) ON DELETE CASCADE,
  session_hash TEXT NOT NULL REFERENCES sessions_new(token_hash) ON DELETE CASCADE,
  p256dh TEXT NOT NULL,
  auth TEXT NOT NULL,
  locale TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
INSERT INTO push_subscriptions_new
  SELECT endpoint, user_id, session_hash, p256dh, auth, locale, created_at FROM push_subscriptions;

-- Leaves first: by the time a table is dropped, no remaining table refers to it.
DROP TABLE push_subscriptions;
DROP TABLE connect_tickets;
DROP TABLE auth_codes;
DROP TABLE sessions;
DROP TABLE devices;
DROP TABLE users;

ALTER TABLE users_new RENAME TO users;
ALTER TABLE sessions_new RENAME TO sessions;
ALTER TABLE auth_codes_new RENAME TO auth_codes;
ALTER TABLE devices_new RENAME TO devices;
ALTER TABLE connect_tickets_new RENAME TO connect_tickets;
ALTER TABLE push_subscriptions_new RENAME TO push_subscriptions;

CREATE INDEX sessions_user ON sessions(user_id);
CREATE INDEX sessions_expiry ON sessions(expires_at);
CREATE INDEX auth_codes_expiry ON auth_codes(expires_at);
CREATE INDEX devices_user ON devices(user_id);
CREATE INDEX connect_tickets_expiry ON connect_tickets(expires_at);
CREATE INDEX push_subscriptions_user ON push_subscriptions(user_id);
CREATE INDEX push_subscriptions_session ON push_subscriptions(session_hash);

-- A sign-in in progress is now keyed by the hash of its `af_` flow id, which
-- the relay's sign-in page carries; `github_state_hash` is the hash of the
-- `os_` state of a GitHub round trip started from that page, spent by the
-- callback. Rows from before this migration were keyed by GitHub's state and
-- can no longer be finished; they expire within minutes.
DELETE FROM oauth_flows;
ALTER TABLE oauth_flows ADD COLUMN github_state_hash TEXT;
CREATE UNIQUE INDEX oauth_flows_github_state ON oauth_flows(github_state_hash);

-- Mailed six-digit codes. One live code per address and purpose; a new one
-- replaces it. `code_hash` is SHA-256 of "<purpose>:<email>:<code>".
CREATE TABLE email_codes (
  email TEXT NOT NULL,
  purpose TEXT NOT NULL CHECK (purpose IN ('signup', 'signin', 'reset', 'bind')),
  code_hash TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (email, purpose)
);
CREATE INDEX email_codes_expiry ON email_codes(expires_at);

-- Fixed-window counters for mail sending and password failures.
CREATE TABLE auth_limits (
  key TEXT PRIMARY KEY,
  window_start INTEGER NOT NULL,
  count INTEGER NOT NULL
);
CREATE INDEX auth_limits_window ON auth_limits(window_start);

-- A GitHub identity that signed in without a bound e-mail address, awaiting
-- one. Keyed by the hash of a `gb_` token handed to the sign-in page, and
-- tied to the flow it belongs to.
CREATE TABLE github_pending (
  token_hash TEXT PRIMARY KEY,
  flow_hash TEXT NOT NULL,
  github_id INTEGER NOT NULL,
  login TEXT NOT NULL,
  avatar_url TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);
CREATE INDEX github_pending_expiry ON github_pending(expires_at);
