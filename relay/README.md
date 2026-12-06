# Earthshine relay

The public service behind Earthshine's account sign-in, remote access and Web
Push, on Cloudflare's Workers Free plan. It replaces the upstream
`openseek-api` service at `moonbit365.com` for these three features.

The contract is `docs/remote-protocol.md` ("Authentication", "auth.*", "Relay
tunnel") and `desktop/pwa/README.md` (the push payload).

## Not provided

- Cloud (Cloud chat and history, the Cloud skill library, account
  preferences, Cloud MCP connectors, Cloud terminal and files, Cloud import),
  the MoonBit365 model provider and share links (conversation and file Share,
  and `/feedback`, which published through shares) were removed from
  Earthshine together with MoonBit365. Share links would need to be rebuilt on
  this relay if they are wanted again.
- Deferred account features: editing the username or avatar, deleting an
  account, and unlinking GitHub. There is also no settings page for linking
  GitHub to an e-mail account later: GitHub is linked when the account signs
  in with GitHub and verifies the same address.
- Bot protection on the sign-in page (Turnstile or similar); the mail and
  password routes rely on the rate limits below.

## Architecture

| Piece | What it holds |
|---|---|
| Worker (`src/index.ts`) | Routing, the sign-in page, e-mail accounts, GitHub OAuth, sessions, devices, tickets, push subscriptions |
| D1 database `DB` (`migrations/`) | `users`, `sessions` (`ts_`), `oauth_flows` (`af_`, `os_`), `auth_codes` (`ac_`), `email_codes`, `auth_limits`, `github_pending` (`gb_`), `devices` (`odt_`), `connect_tickets` (`wst_`), `push_subscriptions` |
| Durable Object `DeviceHub` (`src/hub.ts`) | One per device, SQLite-backed. Holds the host's control socket and splices each browser socket to the data socket the host dials back |
| Static assets `ASSETS` (`public/`) | The browser frontend bundle, served at `/` |

Credentials are stored only as SHA-256 hashes. A sign-in in progress is an
`oauth_flows` row keyed by the hash of an `af_` flow id. Both start routes
store the flow and send the browser to the relay's own sign-in page
(`/v2/auth/signin?flow=af_…`), which offers every method; whichever finishes
first spends the flow and ends it as before: the Desktop and mobile flow with
an `ac_` code at the loopback or app address, the browser flow with the
session cookie. "Continue with GitHub" puts the hash of an `os_` state on the
flow, spent by GitHub's callback. The Desktop and mobile flow uses no cookie;
the browser flow is also bound to the browser that started it by a
short-lived `__Host-es_oauth_…` cookie, checked by every step.

### Accounts

An account has an e-mail address, a GitHub account, or both.

- **Sign-up**: e-mail address, a six-digit code mailed to it, then a
  password. An address that already has an account gets the same answer and
  a "you already have an account" message instead of a code, so the page
  reveals no accounts. A new account's `login` is the address's local part
  and its `avatar_url` is `""`.
- **Sign-in**: e-mail and password; e-mail and a mailed code; or GitHub.
- **Forgot password**: a mailed code, then a new password. Every session of
  the account ends (devices stay registered); the page then signs in.
- **GitHub**: a GitHub account linked to a user with an address signs in.
  Any other (a new one, or a GitHub-only account from before e-mail
  accounts) is held server-side in `github_pending` and the page asks for an
  address and a code mailed to it. A verified address that has an account
  gains the GitHub link, unless that account links another GitHub account
  (refused). Otherwise the address goes to the existing GitHub-only user or
  to a new user. A GitHub-only user cannot take an address that has its own
  account (refused, so neither loses its devices).

Passwords never reach the relay. The page normalizes the address (trimmed,
lowercased) and sends base64url Argon2id(password, salt UTF-8
`"earthshine-v1:" + address`, m = 65536 KiB, t = 3, p = 1, 32 bytes); the
relay checks its shape and stores HMAC-SHA256(`PASSWORD_PEPPER`, that hash),
compared in constant time. Passwords have at least 8 characters (checked by
the page). Changing `PASSWORD_PEPPER` invalidates every password.

Mailed codes have six digits, last 10 minutes, are spent by their first
correct use, and end after 5 tries; a new code replaces the previous one for
the same address and purpose (`signup`, `signin`, `reset`, `bind`).

Limits (`auth_limits`): mail to one address 1 a minute and 5 an hour; mail
requests from one client address (`CF-Connecting-IP`) 20 an hour; 90 mails a
UTC day in all, after which mail requests answer `503 {"error":"daily_mail_limit"}`
(Resend's free plan sends 100 a day). Requests that mail nothing count too,
so the limits reveal no accounts. 10 consecutive wrong passwords lock an
address for 15 minutes; a successful sign-in or reset clears the count.

The sign-in page (`signin/page.ts`, texts in `signin/strings.ts`) is bundled
with Argon2id from `hash-wasm` by `scripts/build-signin.mjs` into
`generated/` (not committed), which the Worker serves; it loads nothing from
other origins. `npm test`, `npm run typecheck`, `wrangler dev` and
`wrangler deploy` run that build first.

Every socket uses the WebSocket Hibernation API: an idle device's hub is
evicted from memory while its sockets stay open, and protocol pings are
answered without waking it. Nothing polls. The only alarm closes a browser
socket whose host did not dial back within 30 seconds.

### Routes

| Route | Auth | What |
|---|---|---|
| `GET /healthz` | – | `ok` |
| `GET /v2/auth/account/start?state&code_challenge&code_challenge_method=S256&port` | – | Native sign-in: the sign-in page, then `http://127.0.0.1:<port>/cb?code=ac_…&state`. Android passes `scheme=<applicationId>` instead of `port` and gets `<scheme>://oauth/complete?code&state` (schemes listed in `APP_RETURN_SCHEMES`) |
| `POST /v2/auth/account/exchange` | – | `{code,code_verifier}` → `{token,user:{user_id,login,avatar_url}}`; the code is spent by the first attempt |
| `GET /v2/auth/login?prompt=select_account&return_to=/path` (alias `/v2/auth/github`) | – | Browser sign-in through the sign-in page; sets the HttpOnly session cookie and returns to the same-origin path |
| `GET /v2/auth/signin?flow=af_…`, `GET /v2/auth/signin.js` | flow (browser flow: its cookie) | The sign-in page. Without `flow` it is the page that binds an address to a GitHub sign-in (`#bind=gb_…&login=…`) |
| `GET /v2/auth/signin/github?flow=af_…` | flow | "Continue with GitHub": redirects to GitHub |
| `GET /v1/auth/callback` | – | GitHub's redirect for both flows: signs in, or redirects to the binding page |
| `POST /v2/auth/email/code` | same origin, flow | `{flow,email,purpose:"signup"\|"signin"\|"reset"}` or `{pending,email,purpose:"bind"}` → `{ok:true}` whether or not the address has an account |
| `POST /v2/auth/email/signup` | same origin, flow | `{flow,email,code,password}` → `{redirect}` |
| `POST /v2/auth/email/password` | same origin, flow | `{flow,email,password}` → `{redirect}`; `401 invalid_credentials`, `429 locked` |
| `POST /v2/auth/email/signin` | same origin, flow | `{flow,email,code}` → `{redirect}` |
| `POST /v2/auth/email/reset` | same origin, flow | `{flow,email,code,password}` → `{redirect}`; ends the account's sessions |
| `POST /v2/auth/github/bind` | same origin, flow | `{pending,email,code}` → `{redirect}`; `409 github_conflict` / `email_taken` |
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

`password` is the page's Argon2id hash, never the password. `{redirect}` is
where the page goes next: the native client's `ac_` address, or the browser's
return path with the session cookie set on this response. Failures are
`{error:"<code>"}`: `flow_expired`, `invalid_request`, `invalid_email`,
`invalid_code`, `not_admitted`, `rate_limited`, `daily_mail_limit`,
`mail_unavailable` and `password_unavailable` (503: no `RESEND_API_KEY` and
`MAIL_FROM`, or no `PASSWORD_PEPPER`), `mail_failed`, `cross_origin`.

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

## Deploying it yourself

Everything runs at one address, `https://earthshine.lunaflow.cn`: the
browser console at `/`, sign-in (including GitHub's callback), the device
API, browser sockets and the Desktop host tunnel. That origin is compiled
into the clients, so the relay must be deployed there.

The steps below assume no prior Cloudflare or GitHub OAuth experience. Run
the commands in a terminal; lines starting with `#` are comments.

### 0. What you need

- The Cloudflare account that holds the `lunaflow.cn` zone (it shows as
  "Active" under Websites in the dashboard). The free plan is enough.
- Owner rights on the Luna-Flow GitHub organization.
- Node.js 20 or later (`node --version`; install from <https://nodejs.org>
  if missing). `npx`, used below, comes with it.
- This repository checked out, and a terminal in its `relay/` directory:

  ```sh
  cd relay
  npm ci        # installs wrangler (Cloudflare's CLI) and the test tools
  ```

### 1. Create the GitHub OAuth App

The relay signs people in with their GitHub account; GitHub needs to know the
relay first.

1. Open <https://github.com/organizations/Luna-Flow/settings/applications>
   (organization Settings, then Developer settings, then OAuth Apps).
2. Click **New OAuth App** and fill in:
   - Application name: `Earthshine`
   - Homepage URL: `https://earthshine.lunaflow.cn`
   - Authorization callback URL:
     `https://earthshine.lunaflow.cn/v1/auth/callback` (exactly this)
   - Leave **Enable Device Flow** unchecked.
3. Click **Register application**. The page shows a **Client ID**; copy it
   somewhere temporary.
4. Click **Generate a new client secret** and copy the secret immediately:
   GitHub shows it only once. If you lose it, generate another.

The relay asks GitHub only for the `read:user` scope: the account's id, login
and avatar. It cannot see repositories or e-mail addresses.

### 2. Log wrangler in to Cloudflare

```sh
npx wrangler login
```

A browser window opens; sign in to Cloudflare and click **Allow**. Check the
result with `npx wrangler whoami`, which prints the account name. If the
login has more than one account, wrangler asks which one to use; pick the one
that holds `lunaflow.cn`.

### 3. Create the database

```sh
npx wrangler d1 create earthshine-relay
```

The output contains a line like `"database_id": "1a2b3c4d-…"`. Open
`wrangler.jsonc`, find `"database_id": "00000000-0000-0000-0000-000000000000"`
and replace the zeros with that id. Commit the change; the id is not a secret.

Then create the tables:

```sh
npx wrangler d1 migrations apply earthshine-relay --remote
```

Answer `y` when asked. Run this command again whenever a new file appears in
`migrations/`; already applied migrations are skipped.

`0004_email_accounts.sql` (e-mail accounts) rebuilds `users` and the tables
that reference it, keeping every user, session, device and push
subscription; GitHub sign-ins in progress at that moment must start again.
Apply it before deploying the Worker that needs it, and export a backup
first:

```sh
npx wrangler d1 export earthshine-relay --remote --output backup.sql
npx wrangler d1 migrations apply earthshine-relay --remote
```

Existing GitHub accounts have no e-mail address; each is asked for one (and
a mailed code) at its next GitHub sign-in, then signs in as before.

### 4. Store the secrets

Secrets live only in Cloudflare, never in a file. Each command asks for the
value; paste it and press Enter. Wrangler may offer to create the Worker
first; answer `y`.

```sh
npx wrangler secret put GITHUB_CLIENT_ID       # the Client ID from step 1
npx wrangler secret put GITHUB_CLIENT_SECRET   # the client secret from step 1
```

For notifications in the browser console (Web Push), generate a key pair and
store both halves:

```sh
node scripts/vapid-keys.mjs                    # prints VAPID_PUBLIC_KEY=… and VAPID_PRIVATE_KEY=…
npx wrangler secret put VAPID_PUBLIC_KEY       # paste the value after VAPID_PUBLIC_KEY=
npx wrangler secret put VAPID_PRIVATE_KEY      # paste the value after VAPID_PRIVATE_KEY=
```

For e-mail accounts, store a password pepper (any long random string; keep
a copy in a password manager: changing or losing it invalidates every
password) and the Resend API key from step 4a:

```sh
openssl rand -base64 48 | tr -d '\n' | npx wrangler secret put PASSWORD_PEPPER
npx wrangler secret put RESEND_API_KEY         # re_… from Resend
```

Without `RESEND_API_KEY` (or `MAIL_FROM`) the mail routes answer
`503 mail_unavailable` and the sign-in page offers GitHub alone; without
`PASSWORD_PEPPER` the password routes answer `503 password_unavailable`.

Without the VAPID keys the relay runs with push off: `/v2/push/key` answers
404, the console hides its notification switch, and `notify` frames are
dropped. Changing the VAPID keys later invalidates every push subscription;
changing the GitHub secret invalidates nothing.

`npx wrangler secret list` shows which secrets are set (not their values).

### 4a. Set up mail (Resend)

Sign-in codes are sent by [Resend](https://resend.com) from
`MAIL_FROM` (`Earthshine <noreply@lunaflow.cn>` in `wrangler.jsonc`). Its
free plan sends 100 messages a day; the relay stops at 90.

1. Create a Resend account and open **Domains**, **Add Domain**. Enter
   `lunaflow.cn` (or a subdomain such as `mail.lunaflow.cn`; then change
   `MAIL_FROM` to an address on it). Pick a region.
2. Resend lists DNS records: a TXT record `resend._domainkey` (DKIM), and for
   the bounce subdomain (`send`) an MX record and a TXT record with SPF
   (`v=spf1 include:amazonses.com ~all`). In the Cloudflare dashboard open
   `lunaflow.cn`, **DNS**, **Records**, and add each one exactly as shown,
   with the proxy status **DNS only**. Optionally add a DMARC TXT record
   `_dmarc` with `v=DMARC1; p=none;`.
3. Back in Resend, click **Verify DNS Records** and wait until the domain
   shows **Verified** (minutes, sometimes longer).
4. Open **API Keys**, **Create API Key** with **Sending access** for that
   domain, and store it with `npx wrangler secret put RESEND_API_KEY`
   (step 4).

Test by creating an account on the sign-in page; the code should arrive
within seconds. `npx wrangler tail` shows `mail failed` with Resend's answer
if it does not.

### 5. Build and stage the browser console

The relay serves the browser console from `public/`, which is not committed.
From the repository root, build the bundle (one heavy build; it compiles the
frontend to JavaScript):

```sh
moon run ./desktop/package/browser -- --release
```

then stage it:

```sh
cd relay
./scripts/stage-frontend.sh          # copies ../desktop/dist/browser
```

`./scripts/stage-frontend.sh <dir>` stages another bundle, for example one
extracted from a Browser release archive. Without a bundle it stages a
placeholder page: sign-in, remote access from Desktop and push still work,
but browsers get no console. Cloudflare limits each static file to 25 MiB.

### 6. Deploy

```sh
npx wrangler deploy
```

The first deploy also attaches the custom domain listed under `routes` in
`wrangler.jsonc`: Cloudflare creates the DNS record for
`earthshine.lunaflow.cn` and its certificate. This fails if the name already
has a DNS record; delete that record in the dashboard (`lunaflow.cn`, DNS,
Records) and deploy again. The certificate can take a few minutes. Then:

```sh
curl https://earthshine.lunaflow.cn/healthz       # prints: ok
```

Open `https://earthshine.lunaflow.cn` in a browser and sign in (create an
account or continue with GitHub) to try it end to end. The Worker has no `workers.dev` address
(`"workers_dev": false`), so this domain is its only origin. No second
domain (such as `relay.lunaflow.cn`) is bound: static files are served before
the Worker runs, so an alias would serve the whole console and its sign-in
on a second origin.

Redeploy (steps 5 and 6) after each frontend release; hosts and the browser
bundle are versioned together (see `desktop/AGENTS.md`).

### Optional settings

In `wrangler.jsonc`, under `vars`:

- `ALLOWED_GITHUB_LOGINS`: a comma-separated list of GitHub logins admitted
  to sign in, e.g. `"alice,bob"`. Empty admits every GitHub account.
- `ALLOWED_EMAILS`: a comma-separated list of e-mail addresses that may
  create an account, at sign-up or when a GitHub sign-in binds a new
  address. Empty (the default) is open registration. Existing accounts are
  not affected.
- `MAIL_FROM`: the sender of sign-in mail, on a domain verified at Resend.
- `VAPID_SUBJECT`: the contact claim in push requests, e.g.
  `"mailto:ops@lunaflow.cn"`. Defaults to the origin.

Logs: `npx wrangler tail` streams the Worker's requests and errors live;
the dashboard (Workers & Pages, `earthshine-relay`, Logs) keeps them too.

### Changing the origin

The origin appears in all of these, which must change in the same commit:

- `relay/wrangler.jsonc`: `routes` and `vars.PUBLIC_ORIGIN`;
- `desktop/protocol/relay_origin.mbt`, `RelayOrigin` (Desktop, the desktop
  frontend and the console proxy derive from it, including the host tunnel
  `wss://<host>/v1/tunnel`);
- `android/app/src/main/java/cn/lunaflow/earthshine/ConsoleOrigin.kt`, `HOST`;
- `ios/Earthshine/AccountFlow.swift`, `Console.origin`,
  `ios/Earthshine/ConsoleNavigation.js` and `ios/package-browser.py`;
- the GitHub OAuth App's callback URL.

## Development

```sh
npm ci
npm test                      # vitest in the Workers runtime (Miniflare)
npm run typecheck
cp .dev.vars.example .dev.vars # fill in a development OAuth App and a pepper
npx wrangler d1 migrations apply earthshine-relay --local
npx wrangler dev
```

For `wrangler dev`, register a second OAuth App whose callback is
`http://localhost:8787/v1/auth/callback`, and set `PUBLIC_ORIGIN` in
`.dev.vars`. Without a `RESEND_API_KEY` the page offers GitHub alone; with
an invalid one, code requests answer `mail_failed`. A Desktop build signs in only at its compiled origin; to tunnel a
development host through a local relay, register a device against it and
start the host with `EARTHSHINE_RELAY_URL=ws://localhost:8787/v1/tunnel` and
`EARTHSHINE_DEVICE_TOKEN=odt_…`.
