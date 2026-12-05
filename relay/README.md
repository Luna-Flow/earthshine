# Earthshine relay

The public service behind Earthshine's account sign-in, remote access and Web
Push, on Cloudflare's Workers Free plan. It replaces the upstream
`openseek-api` service at `moonbit365.com` for these three features only:
Cloud chat and history, session sharing and the MoonBit365 model provider are
not provided here.

The contract is `docs/remote-protocol.md` ("Authentication", "auth.*", "Relay
tunnel") and `desktop/pwa/README.md` (the push payload).

## Architecture

| Piece | What it holds |
|---|---|
| Worker (`src/index.ts`) | Routing, GitHub OAuth, sessions, devices, tickets, push subscriptions |
| D1 database `DB` (`migrations/`) | `users`, `sessions` (`ts_`), `auth_codes` (`ac_`), `devices` (`odt_`), `connect_tickets` (`wst_`), `push_subscriptions` |
| Durable Object `DeviceHub` (`src/hub.ts`) | One per device, SQLite-backed. Holds the host's control socket and splices each browser socket to the data socket the host dials back |
| Static assets `ASSETS` (`public/`) | The browser frontend bundle, served at `/` |

Credentials are stored only as SHA-256 hashes. OAuth state is sealed with
`SESSION_SECRET` (HMAC) and bound to the starting browser with a short-lived
cookie, so the relay keeps no row for a sign-in in progress.

Every socket uses the WebSocket Hibernation API: an idle device's hub is
evicted from memory while its sockets stay open, and protocol pings are
answered without waking it. Nothing polls. The only alarm closes a browser
socket whose host did not dial back within 30 seconds.

### Routes

| Route | Auth | What |
|---|---|---|
| `GET /healthz` | – | `ok` |
| `GET /v2/auth/account/start?state&code_challenge&code_challenge_method=S256&port` | – | Native sign-in: GitHub, then `http://127.0.0.1:<port>/cb?code=ac_…&state`. Android passes `scheme=<applicationId>` instead of `port` and gets `<scheme>://oauth/complete?code&state` (schemes listed in `APP_RETURN_SCHEMES`) |
| `POST /v2/auth/account/exchange` | – | `{code,code_verifier}` → `{token,user:{user_id,login,avatar_url}}`; the code is spent by the first attempt |
| `GET /v2/auth/login?prompt=select_account&return_to=/path` (alias `/v2/auth/github`) | – | Browser sign-in; sets the HttpOnly session cookie and returns to the same-origin path |
| `GET /v1/auth/callback` | – | GitHub's redirect for both flows |
| `POST /v2/auth/session` | cookie, same origin | The cookie session as `{token,user}` for Bearer use |
| `GET /v2/auth/me`, `POST /v2/auth/logout` | Bearer, else cookie | An invalid Bearer is 401 and never falls back to the cookie |
| `GET /v2/devices`, `POST /v2/devices` | Bearer | `{devices:[{id,name,hostname?,online,created_at}]}`; `{name,hostname?}` → `{device_token,device:{id,name}}` |
| `DELETE /v2/devices/<id>` | account Bearer, or the device's own `odt_` | The host gets `fail`; all its streams close |
| `POST /v2/devices/<id>/connect-ticket` | Bearer | `{ticket:"wst_…",expires_in:60}`, one use |
| `GET /v2/devices/<id>/ws?ticket=` | ticket | Browser socket |
| `GET /v1/tunnel` | `Authorization: Bearer odt_…` | Host control socket: `register`/`registered`/`fail`/`open`/`notify` |
| `GET /v1/tunnel/<device>.<random>` | stream id | Host data socket for one `open` |
| `GET /v2/push/key`, `PUT`/`DELETE /v2/push/subscription`, `POST /v2/push/test` | Bearer (key: none) | Web Push for the console |
| `/d/<device>/…`, `/console/…` | – | Redirects from older links |
| everything else | – | The frontend bundle; application routes fall back to `index.html` |

An account sees, tickets and removes only its own devices. The host sends its
device token in the `Authorization` header of the `/v1/tunnel` upgrade (and
again in `register`), so the Worker can route the socket to the device's hub
before the first frame. A missing, unknown or revoked token is answered with a
`fail` frame, which stops the host from retrying.

### Free-plan budget

Workers Free allows 100,000 requests a day, shared by the Worker and the
Durable Objects. Static asset requests are free. Each WebSocket message into a
hub counts as 1/20 of a request; a turn that streams many events costs a few
hundred messages, so heavy daily use of many devices can reach the cap. Pings
and idle sockets cost nothing. WebSocket messages are limited to 32 MiB by the
platform, below the 128 MiB request frames the desktop host accepts, so very
large attachments over remote access fail at the relay.

## What you do yourself

You need a Cloudflare account (the free plan is enough), Node.js 20 or later,
and owner rights on the Luna-Flow GitHub organization.

### 1. Choose the origin

The default is `https://earthshine-relay.luna-flow.workers.dev`: the Worker
name `earthshine-relay` on a `workers.dev` subdomain named `luna-flow`. Pick
the subdomain in the Cloudflare dashboard (Workers & Pages, "Your subdomain").
If you choose another subdomain or a custom domain, the origin changes, and
then it must be changed in all of these, in the same commit:

- `relay/wrangler.jsonc`, `vars.PUBLIC_ORIGIN`;
- `desktop/protocol/relay_origin.mbt`, `RelayOrigin` (Desktop, the desktop
  frontend and the console proxy);
- `android/app/src/main/java/cn/lunaflow/earthshine/ConsoleOrigin.kt`, `HOST`;
- `ios/Earthshine/AccountFlow.swift`, `Console.origin`,
  `ios/Earthshine/ConsoleNavigation.js` and `ios/package-browser.py`;
- the GitHub OAuth App's callback URL (step 2).

### 2. Register the GitHub OAuth App

In GitHub: Luna-Flow organization, Settings, Developer settings, OAuth Apps,
New OAuth App.

- Application name: Earthshine
- Homepage URL: the origin, e.g. `https://earthshine-relay.luna-flow.workers.dev`
- Authorization callback URL: `<origin>/v1/auth/callback`
- Leave "Enable Device Flow" off.

The relay asks only for the `read:user` scope (identity). Generate a client
secret and keep it for step 4.

### 3. Log in and create the database

```sh
cd relay
npm ci
npx wrangler login
npx wrangler d1 create earthshine-relay
```

Copy the printed `database_id` into `wrangler.jsonc`, then create the tables:

```sh
npx wrangler d1 migrations apply earthshine-relay --remote
```

### 4. Set the secrets

Each command prompts for the value; nothing is written to a file.

```sh
npx wrangler secret put GITHUB_CLIENT_ID
npx wrangler secret put GITHUB_CLIENT_SECRET
openssl rand -base64 48 | npx wrangler secret put SESSION_SECRET
node scripts/vapid-keys.mjs        # prints a key pair
npx wrangler secret put VAPID_PUBLIC_KEY
npx wrangler secret put VAPID_PRIVATE_KEY
```

Without the VAPID keys the relay runs with push off: `/v2/push/key` answers
404, the console hides its notification switch, and `notify` frames are
dropped. Rotating `SESSION_SECRET` only invalidates sign-ins that are in
progress. Rotating the VAPID keys invalidates every push subscription.

Optional variables in `wrangler.jsonc`: `ALLOWED_GITHUB_LOGINS` (a
comma-separated allowlist; empty admits every GitHub account) and
`VAPID_SUBJECT` (defaults to the origin).

### 5. Stage the frontend and deploy

The relay serves the browser console from `public/`, which is not committed.
Build the bundle from the repository root (one heavy build; it compiles the
frontend to JavaScript):

```sh
moon run ./desktop/package/browser -- --release
```

then stage it and deploy:

```sh
cd relay
./scripts/stage-frontend.sh          # copies ../desktop/dist/browser
npx wrangler deploy
curl https://earthshine-relay.luna-flow.workers.dev/healthz
```

`stage-frontend.sh <dir>` stages another bundle, for example one extracted
from a Browser release archive. Without a bundle it stages a placeholder page:
sign-in, remote access from Desktop and push still work, but browsers get no
console. Redeploy after each frontend release; hosts and the browser bundle
are versioned together (see `desktop/AGENTS.md`).

### 6. Optional: a custom domain

Add the domain to Cloudflare, then in the Worker's settings add it under
Domains & Routes (Custom Domain). Change the origin everywhere listed in
step 1, including the OAuth App's callback URL, and rebuild the clients. The
`workers.dev` route can then be turned off.

## Development

```sh
npm ci
npm test                      # vitest in the Workers runtime (Miniflare)
npm run typecheck
cp .dev.vars.example .dev.vars # fill in a development OAuth App
npx wrangler d1 migrations apply earthshine-relay --local
npx wrangler dev
```

For `wrangler dev`, register a second OAuth App whose callback is
`http://localhost:8787/v1/auth/callback`, and set `PUBLIC_ORIGIN` in
`.dev.vars`. A Desktop build signs in only at its compiled origin; to tunnel a
development host through a local relay, register a device against it and
start the host with `EARTHSHINE_RELAY_URL=ws://localhost:8787/v1/tunnel` and
`EARTHSHINE_DEVICE_TOKEN=odt_…`.
