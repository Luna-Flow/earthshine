-- Sign-ins in progress. GitHub's `state` parameter is an `os_` token; this
-- row, keyed by its hash, holds where the round trip returns, and the
-- callback deletes it on first use. Expired rows are removed opportunistically
-- when a new sign-in starts.
CREATE TABLE oauth_flows (
  state_hash TEXT PRIMARY KEY,
  -- 'account' (desktop and mobile PKCE) or 'browser' (cookie session).
  kind TEXT NOT NULL CHECK (kind IN ('account', 'browser')),
  -- account: the client's own state, PKCE challenge and return address
  -- (a loopback port or an app scheme).
  client_state TEXT,
  code_challenge TEXT,
  port INTEGER,
  scheme TEXT,
  -- browser: the same-origin path to return to, and the name suffix of the
  -- cookie that binds the round trip to the browser that started it.
  return_to TEXT,
  browser_nonce TEXT,
  expires_at INTEGER NOT NULL
);
CREATE INDEX oauth_flows_expiry ON oauth_flows(expires_at);
