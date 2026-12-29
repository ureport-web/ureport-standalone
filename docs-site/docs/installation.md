---
sidebar_position: 2
title: Installation
description: Self-host UReport with Docker Compose or bare metal. Covers prerequisites, configuration reference, Redis caching, first login setup, reverse proxies and health checks.
---

# Installation

Self-host UReport on your own infrastructure. Choose Docker (recommended) or bare metal.

Once the server is running, send it test results with a [reporter or the raw API](./getting-started.md), and configure users and lanes in [Administration](./administration.md).

---

## Option A — Docker (recommended)

### How do I run UReport with Docker Compose?

No local Node.js or MongoDB install required — the stack starts the app and a MongoDB container together.

**Step 1: Clone and start**

```bash
git clone https://github.com/ureport-web/ureport-standalone.git
cd ureport-standalone
docker compose -f docker/docker-compose.yml up --build -d --wait
```

`--build` compiles the app image from the `Dockerfile` at the repository root (Node 22) — there is no pre-built image to pull. `--wait` returns only when both containers report healthy, so the app is ready when the command finishes. MongoDB (`mongo:6`) is bundled and is **not** published on a host port. To look inside it: `docker compose -f docker/docker-compose.yml exec mongodb mongosh ureport`.

On every start the container runs `initialize.js` first, then starts the server. `initialize.js` seeds the default accounts, system settings and dashboard templates only when the database has no users, so restarting is safe.

Open **http://localhost:8080**. That address shows the landing page; the application itself is served under **http://localhost:8080/nextgen/**. Default login: **admin / changeme**.

**Step 2: (Optional) Custom credentials or external DB**

Copy `.env.example` to `.env` and edit it before the first startup:

```bash
cp .env.example .env
# edit .env, then:
docker compose --env-file .env -f docker/docker-compose.yml up --build -d --wait
```

`--env-file .env` makes sure the file in the repository root is used, because the compose file lives in `docker/`.

```bash title=".env"
# Copy to .env to override defaults.

# --- Admin credentials (applied on first start when DB is empty) ---
# ADMIN_EMAIL=admin@example.com
# ADMIN_PASSWORD=changeme
# DEMO_PASSWORD=1234

# --- External MongoDB (optional) ---
# If set, the bundled 'mongodb' container is not used by the app.
# You can remove the 'mongodb' service and the app's 'depends_on' entry from docker/docker-compose.yml.
# DBHost=mongodb+srv://user:pass@cluster.mongodb.net/ureport
# DBHost=mongodb://user:pass@your-server:27017/ureport

# --- Cache (optional) ---
# Without any of these set, the server uses an in-process cache (node-cache).
# That works fine for a single instance. For multi-instance / production
# deployments use Redis or AWS ElastiCache/Valkey so all nodes share the same cache.
#
# Option A — Redis or Valkey via URL (simplest):
# REDIS_URL=redis://localhost:6379
# VALKEY_URL=valkey://localhost:6379
#
# Option B — AWS ElastiCache (Valkey) with IAM auth:
# VALKEY_PRIMARY_ENDPOINT=my-cluster.abc123.cache.amazonaws.com
# VALKEY_USER=my-iam-user
# VALKEY_REPLICATION_GROUP=my-replication-group-id
# AWS_REGION=us-east-1
```

:::warning[Credentials apply once]
Values in `.env` for `ADMIN_EMAIL`, `ADMIN_PASSWORD` and `DEMO_PASSWORD` are only applied on the **first startup**, when the database has no users. Changing them later does not change existing accounts — change passwords in the UI ([Users](./administration.md#user-management) or **Account**).
:::

### Does data persist across restarts?

Yes. MongoDB data is stored in a named Docker volume (`mongo_data`, prefixed with the project name `ureport-standalone`) and survives container restarts and rebuilds. `docker compose -f docker/docker-compose.yml down` stops the stack and keeps the data. Adding `-v` deletes the volume, and with it all your data.

### Can I use an external MongoDB instead of the bundled one?

Set `DBHost` in `.env` to your MongoDB URI (Atlas, a self-managed replica set, or AWS DocumentDB). The app then ignores the bundled `mongodb` container. To stop it from starting, remove the `mongodb` service **and** the app's `depends_on` entry from `docker/docker-compose.yml`; otherwise the app waits for a database container that no longer exists.

---

## Option B — Bare Metal

### What do I need before installing?

- **Node.js 22.x** — runtime for the server (`engines` in `package.json` is `22.x`; `.node-version` pins 22.22.3). Node 23+ breaks the bundled MongoDB driver's `mongodb+srv` URI parsing — see Troubleshooting.
- **MongoDB 3 or newer** — database (local, Atlas, or AWS DocumentDB)

### How do I get UReport running without Docker?

**Step 1: Clone the repository**

```bash
git clone https://github.com/ureport-web/ureport-standalone.git
cd ureport-standalone
npm install
```

**Step 2: Configure your database**

Edit `config/dev.json` with your MongoDB connection string and desired port:

```json title="config/dev.json"
{
  "DBHost": "mongodb://localhost:27017/ureport",
  "PORT": 4100,
  "REDIS_URL": "redis://localhost:6379"
}
```

For production, edit `config/production.json` — or set the `DBHost` environment variable to override the config file.

**Step 3: Seed the database**

This creates the default accounts, initial system settings and dashboard templates. Safe to re-run — it does nothing if any user already exists.

```bash
npm run initialize
```

**Step 4: Start the server**

```bash
npm start
```

The server starts on the port configured in step 2 (default **4100** for dev). Open `http://localhost:4100/nextgen/`.

---

## Running in Production (bare metal)

Set `NODE_ENV=production` before starting. This switches the server to `config/production.json`, which has the placeholder `"DBHost": "your prod db"` — so set the real value with the `DBHost` environment variable or by editing the file:

```bash
DBHost="mongodb+srv://user:pass@cluster.mongodb.net/ureport" \
ADMIN_PASSWORD="a-strong-password" \
NODE_ENV=production npm run initialize   # first time only

DBHost="mongodb+srv://user:pass@cluster.mongodb.net/ureport" \
NODE_ENV=production npm start
```

Outside the test environment the server runs as a cluster, with one worker per CPU up to a maximum of **4** (2 when `NODE_ENV=dev`). A worker that crashes is restarted automatically.

:::danger[Production refuses the default admin password]
With `NODE_ENV=production`, `npm run initialize` stops with an error instead of creating the `admin` and `operator` accounts while `ADMIN_PASSWORD` is unset or `changeme`. The error suggests a random value. Other environments only print a warning.
:::

### Behind a reverse proxy

The server trusts exactly **one** proxy hop (`trust proxy` = 1), so rate limits and audit-log IP addresses use the client address forwarded by nginx or an AWS load balancer. Two things to check:

- Forward the original client address and protocol (`X-Forwarded-For`, `X-Forwarded-Proto`). With `NODE_ENV=production` the session cookie is marked `Secure`, so the browser only keeps it over HTTPS: serve production through HTTPS (terminate TLS at the proxy), otherwise logins appear to succeed but the next request is signed out.
- If you use [ureport-agent](./ureport-agent.md), the proxy must also pass **WebSocket upgrades** for the path `/ws/agent`.

---

## First Login

### What are the default credentials?

| Username | Default password | Role | Notes |
|---|---|---|---|
| `admin` | `changeme` | Admin | Email `admin@example.com` |
| `operator` | `changeme` (or the value of `ADMIN_PASSWORD`) | Operator | Email `operator@example.com` |
| `demo` | `1234` | Viewer | **Cannot log in** on a normal install |

All three accounts are created by the same initialisation script, on first startup only. The `demo` account is seeded but login is refused (`Invalid username or password`) unless the server runs with `UREPORT_IS_DEMO=true`, which is meant for public read-only demo instances. Every other instance can ignore it.

Override the seed values with environment variables **before** the first start (`.env` for Docker, shell variables before `npm run initialize` for bare metal):

| Variable | Default |
|---|---|
| `ADMIN_EMAIL` | `admin@example.com` |
| `ADMIN_PASSWORD` | `changeme` |
| `OPERATOR_EMAIL` | `operator@example.com` |
| `OPERATOR_PASSWORD` | the value of `ADMIN_PASSWORD`, else `changeme` |
| `DEMO_PASSWORD` | `1234` |

:::warning[Change the admin password]
If you did not set `ADMIN_PASSWORD` before the first start, change the `admin` and `operator` passwords immediately after your first login (**Account → Security**).
:::

### How do other users get access?

Users self-register at `/signup`. Every self-registered account is created with the **Viewer** role. How it becomes active depends on whether email is configured:

**With email configured (recommended)**

User registers → receives a confirmation email → clicks the link (valid for 24 hours) → account becomes *active* automatically. No admin action needed.

**Without email configured**

User registers → account stays *pending* → an admin must approve it on the **Users** page (**Administration → Users**, *Pending* tab) before the user can log in.

To configure email go to **Settings → Integrations → Email Notification** and enter the sender and password (or SMTP details). Email needs both a sender address and a password stored; a Custom SMTP setup with no password does not send confirmation emails, so new users stay pending. See [Notifications](./notifications.md#email-setup).

Admins can also create users directly (**Users → Create user**) and change a user's role (admin, operator or viewer) from the same page. See [User Management](./administration.md#user-management).

:::info[One session per user]
Logging in terminates the user's other sessions: the older browser is signed out with "Signed out — another login was detected." Browser sessions last 7 days. API tokens are not affected.
:::

### Seat limits

Without a licence key the server runs the **Community** plan: up to **5 active users**. Creating or approving a sixth user fails with `User seat limit reached`. Paste a licence key under **Settings → License** to raise the limit. Community also limits [Insights](./insights.md) to periods of 31 days or less.

---

## API Token

### How do I get an API token to push test results?

Each user can generate a personal API token: click your avatar or **Account** → **API token** tab → **Generate token**. The full token is shown **once** — copy it immediately; afterwards only a masked preview is shown. Generating a new token replaces the old one, and **Revoke token** deletes it.

Use the token in the `Authorization: Bearer <token>` header when calling the REST API, or as `apiToken` in a reporter configuration. The token carries the permissions of the user who created it, so create it from an account with the **Operator** role or higher — a Viewer token cannot create builds or tests.

---

## Configuration Reference

### Where does UReport read its configuration?

Configuration is loaded from the `config/` directory based on the `NODE_ENV` value:

| File | Used when |
|---|---|
| `config/dev.json` | `NODE_ENV=dev` (default when `NODE_ENV` is not set) |
| `config/production.json` | `NODE_ENV=production` (the `Dockerfile` sets this) |
| `config/docker.json` | `NODE_ENV=docker` (set by the Docker Compose file; points at the `mongodb` service) |
| `config/test.json` | `NODE_ENV=test` |
| `config/seed.json` | `NODE_ENV=seed` (used by `npm run seed:demo`) |

Each file supports these keys:

| Key | Description | Dev default | Prod default |
|---|---|---|---|
| `DBHost` | MongoDB connection string | mongodb://localhost:27017/ureport | `your prod db` (placeholder — set it) |
| `PORT` | HTTP port the server listens on | 4100 | 8080 |
| `REDIS_URL` | Redis/Valkey cache URL (optional) | redis://localhost:6379 | (not set) |

The cache keys, `LOG_LEVEL` and `FEATURE_SERVER_URL` can also be placed in the config file.

### Can I override config values with environment variables?

Yes. These environment variables take precedence over the config files:

| Variable | Overrides | Notes |
|---|---|---|
| `DBHost` | `config.DBHost` | Useful in Docker / cloud deployments. Passwords in the URL are masked in the server log. |
| `PORT` | `config.PORT` | Falls back to 3000 if neither is set |
| `NODE_ENV` | (selects config file) | Defaults to `dev` |
| `ADMIN_EMAIL`, `ADMIN_PASSWORD`, `OPERATOR_EMAIL`, `OPERATOR_PASSWORD`, `DEMO_PASSWORD` | Seed accounts | Read by `initialize.js`, first startup only (see [First Login](#first-login)) |
| `LOG_LEVEL` | `config.LOG_LEVEL` | `debug`, `info`, `warn` or `error`. Default `info` when `NODE_ENV=production`, otherwise `debug`. Logs go to the console and to `log/app.log` (rotated daily). |
| `REDIS_URL` | Redis/Valkey URL | e.g. `redis://localhost:6379` |
| `VALKEY_URL` | Valkey URL (converted to redis://) | `valkey://` and `valkeys://` are accepted. Alternative to `REDIS_URL` |
| `VALKEY_PRIMARY_ENDPOINT` | AWS ElastiCache hostname | IAM auth mode — requires `VALKEY_USER` + `VALKEY_REPLICATION_GROUP` |
| `VALKEY_USER` | IAM-enabled Valkey user | IAM auth mode |
| `VALKEY_REPLICATION_GROUP` | Replication group ID | IAM auth mode |
| `AWS_REGION` | AWS region | IAM auth mode — defaults to us-east-1. Environment variable only |
| `HEAL_SIGNING_SECRET` | Auto-heal job signing | Optional. Must match `signing_secret` on every [ureport-agent](./ureport-agent.md#security-options) |
| `FEATURE_SERVER_URL` | Plugin download server | Needed for one-click plugin install in the Plugin Center; without it use **Upload .tar.gz** |
| `UREPORT_IS_DEMO` | Demo mode | `true` makes the instance read-only for everyone and enables the `demo` login. Do not set it on a real instance. |
| `UREPORT_DISABLE_RATE_LIMIT` | Rate limits | `true` switches rate limiting off for load or end-to-end testing. Ignored (with a warning) when `NODE_ENV=production`. |

### Does UReport support Redis for caching?

Yes. By default the server uses an in-process cache (node-cache) — no setup needed, and fine for a single instance.

For multi-instance deployments, point all nodes at a shared Redis or AWS ElastiCache (Valkey) instance using one of the variables above, so every node sees the same cached data.

:::info[Which cache is active?]
At startup the server logs the mode. With nothing configured it logs `[cache] No cache configured, using node-cache`. You can also read it from the unauthenticated endpoint `GET /api/version`: `cache.mode` is `node-cache`, `redis-url` or `valkey-iam`, and `cache.connected` says whether the Redis connection is ready.
:::

---

## Operating the Server

### How do I check that the server is healthy?

`GET /api/version` needs no login and returns the app version, whether email is configured (`smtpConfigured`), the cache mode and the licence summary. Use it for load-balancer or container health checks.

### Where is the API documentation?

Interactive Swagger docs are served at `/api-docs/` (not on demo instances). The **Help → API Doc** menu item opens it.

### How do I install plugins?

The **Auto-Triage**, **Auto-Heal**, **Notifications** and **SSO** features ship as plugins. A licensed admin installs them from **Administration → Plugin Center** — one click when `FEATURE_SERVER_URL` is configured, or **Upload .tar.gz** otherwise. Auto-Heal needs Auto-Triage installed first. After an update the card shows *Restart Required*; restart the server to load the new version.

### Can I try UReport with sample data?

`npm run seed:demo` loads sample products (such as "Acme") with builds, relations, triage, quarantine and auto-heal data. It lists the collections it will modify and asks for confirmation; `npm run seed:demo:auto` skips the prompt. By default it writes to the database in `config/seed.json` (`ureport_seed`), but an exported `DBHost` environment variable wins, so check it first. The script clears the sample products' existing data before re-seeding, and refuses a non-local database unless you pass `--allow-remote`.

---

Next: [Getting Started →](./getting-started.md)
