# UReport

uReport is an open-source automation reporting platform designed for modern QA and engineering teams.

It centralizes test execution results across frontend, backend, API, and distributed automation frameworks into a unified, searchable reporting experience.

Unlike traditional static HTML reports, uReport focuses on actionable test intelligence:

- centralized reporting
- execution visibility
- flaky test analysis
- CI/CD integration
- scalable multi-framework support

Built for teams adopting AI-driven QA workflows, uReport helps organizations reduce debugging time, improve release confidence, and gain real-time visibility into automation health across projects and environments.

Free and open-source.

**Live demo:** https://ureportlab.com/ | **Docs:** https://ureportlab.com/docs/

## 🚀 How it solves it

Two integration paths — pick what fits your workflow:

- **Official reporters** for [Playwright](https://www.npmjs.com/package/ureport-playwright-reporter), [Jest](https://www.npmjs.com/package/ureport-jest-reporter), and [pytest](https://pypi.org/project/ureport-pytest-reporter/) push results automatically from CI — zero manual work
- **MCP endpoint** lets Claude Code (or any MCP client) query your test data in plain English — no browser required

Once data is in, uReport does the heavy lifting:

- **AI root cause analysis** classifies failures and suggests fixes with one click — results cached by error fingerprint so sibling tests get analysis for free
- **Dashboards** surface pass rate trends, flakiness patterns, and team-level health at a glance
- **Quarantine system** suppresses known-flaky noise automatically; entries expire after 90 days
- **Auto-analysis** re-tags repeated failures based on previous investigations — no manual re-triage

## ⚡ Quick Start

### Option A — Docker (recommended, no prerequisites)

```bash
docker compose -f docker/docker-compose.yml up --build -d --wait
```

`--build` compiles the app image from the `Dockerfile` at the repository root — no pre-built image to pull. The stack runs on **Node 22**, and `--wait` returns only once both containers report healthy, so the app is ready when the command finishes.

Open `http://localhost:8080`. Default credentials: **admin / changeme**, **demo / 1234**.

MongoDB is bundled — no separate install needed, and it is **not** published on a host port. Data persists in a named Docker volume.

> **Working on uReport itself?** Two compose files, no override needed: the normal
> stack (`docker/docker-compose.yml`, port `8080`) and the seeded E2E stack
> (`docker/docker-compose.e2e.yml`, port `4100`, which the dev server proxies to).
> MongoDB is not published on the host; inspect it with
> `docker compose -f docker/docker-compose.yml exec mongodb mongosh ureport`.

### Option B — E2E / test stack (seeded, feeds the dev server)

`docker/docker-compose.e2e.yml` runs a second stack on **http://localhost:4100** with its
own database volume, the demo data seeded on every start, and rate limiting off (local
only, refused when `NODE_ENV=production`). The Angular dev server (`npm start`, `:4300`)
already proxies `/api` to `localhost:4100`, so the UI and the Playwright suite both talk
to this stack while the normal stack keeps `8080`.

```bash
docker compose -f docker/docker-compose.e2e.yml up -d --build --wait
# then, from ureport-frontend-nextgen:  npm start   and   npx playwright test
docker compose -f docker/docker-compose.e2e.yml down -v   # wipe only the test data
```

**Custom credentials or external DB:** copy `.env.example` to `.env` and edit before running.

```bash
cp .env.example .env
# edit .env, then:
docker compose -f docker/docker-compose.yml up --build -d --wait
```

> Credentials set in `.env` only take effect on the **first** startup (when the DB is empty).

---

### Option B — Bare metal

**Prerequisites:** Node.js **22.x** (pinned in `engines`, `.node-version`, `.nvmrc` and the Docker image — Node 23+ breaks the bundled MongoDB driver's `mongodb+srv` URI parsing; see Troubleshooting), MongoDB ≥ 3.0

1. Clone the repo.
2. Run `npm install`.
3. Edit `config/dev.json` — set `DBHost` and `PORT` if the defaults don't fit your environment.
4. Run `npm run initialize` to seed the database (creates the admin user, system settings, and dashboard templates).
5. Run `npm start`.
6. Open `http://localhost:4100` in your browser.

With `NODE_ENV=production`, `npm run initialize` refuses to create the admin and operator while the password is still `changeme`, so set `ADMIN_PASSWORD` first.
Default credentials: **admin / changeme** (override with `ADMIN_PASSWORD` env var)

---

Send your first results with an official reporter — see [Sending Test Data](#sending-test-data) below.

## 🧠 Architecture Overview

```
  Playwright / Jest / pytest
         │  (POST /api/build, /api/test/multi)
         ▼
  ┌─────────────────────────┐
  │   Express server        │
  │   (Node / CoffeeScript) │
  │                         │
  │  REST API               │
  │  MCP endpoint (/mcp)    │
  │  AI provider clients    │
  └────────────┬────────────┘
               │
          MongoDB
               │
       ┌───────┴────────┐
       │                │
  Angular UI      Claude Code /
  (browser)      MCP client (Configurable & Optional)
```

- **Backend:** Express + CoffeeScript, runs as cluster in production
- **Database:** MongoDB — two main collections: `Build` and `Test`
- **Frontend:** Angular SPA served as static bundle from the same server
- **MCP:** built-in at `/mcp` — no extra service needed
- **AI:** stateless calls to external providers; results cached by error fingerprint

## Features

### 🤖 AI Root Cause Analysis

Any failing test can be analyzed by an LLM with a single click from the test detail panel:

- **"Analyze with AI"** button on any failing test
- LLM receives: error message, stack trace, step context, and prior run history
- Returns: root cause category, confidence score, explanation, and suggested fix
- **Root cause categories:** Code Defect, Test Flakiness, Environment Issue, Configuration Error, Test Data Issue, Infrastructure Issue
- Results are cached by error fingerprint — sibling tests sharing the same error get free analysis
- **Human feedback loop:** confirm or override the AI prediction to track accuracy over time

**Supported providers** (configured in Settings):

| Provider             | Notes                                          |
| -------------------- | ---------------------------------------------- |
| AWS Bedrock (Claude) | Recommended for enterprise                     |
| Anthropic Claude API | Direct API — good if using Claude company-wide |
| OpenAI               | GPT-4o-mini default                            |
| Google Gemini        | gemini-2.0-flash                               |
| Ollama               | Local/air-gapped deployments                   |

---

### 🔌 MCP Server — AI Assistant Integration

ureport ships a built-in [Model Context Protocol](https://modelcontextprotocol.io) (MCP) server at `POST /mcp`, letting you query your test data in plain English from any MCP-compatible AI assistant — no browser required.

**MCP is not Claude-only.** Any compatible client works: Claude Desktop, Claude Code, Cursor, Windsurf, Cline, Continue.dev, and others.

**Available tools:**

| Tool                  | Description                                                                                     |
| --------------------- | ----------------------------------------------------------------------------------------------- |
| `list_presets`        | List all saved presets — call this first to discover valid preset names                         |
| `list_builds`         | List recent builds matching a saved preset                                                      |
| `search_builds`       | List recent builds using explicit filters (product, type, platform, team, browser, etc.)        |
| `get_statistics`      | Pass/fail stats and pass rate trends for builds matching a preset                               |
| `search_statistics`   | Pass/fail stats using explicit filters                                                          |
| `get_relation_fields` | Discover available tags, components, teams, and custom fields before using `get_tests`          |
| `get_tests`           | Get individual test results with rich filtering: status, name, tag, partner code, XRAY ID, etc. |

**Example prompts:**

- _"Show me the latest nightly build results"_
- _"What's the pass rate trend over the last 20 builds for the PythonAPI preset?"_
- _"Find all failing tests for partner code AC in the latest nightly run"_
- _"Search for XRAY-768 across all tests"_
- _"Show me tests tagged with Payment Auth/Capture that failed on Safari"_
- _"Which builds have more than 5 failures today?"_

**Setup:** point your MCP client at `POST <ureport-backend-url>/mcp`. See [`docs/mcp.md`](docs/mcp.md) for full tool reference, connection config, and query examples.

---

### Dashboard Builder

Drag-and-drop grid layout with configurable widgets: pass rate line charts, pie charts, bar charts, treemaps, heatmaps, summary cards, and analysis tables.

![Dashboard Builder](docs/screenshots/dashboards_1.png)
![Dashboard Builder](docs/screenshots/dashboards_2.png)
![Dashboard Builder](docs/screenshots/dashboards_3.png)

---

### Test Results Explorer

Browse test results in four switchable views: tree (class/suite hierarchy), list, build comparison (side-by-side A/B/C coloring), and timeline (slider-based time range filter).

![Test Results Explorer](docs/screenshots/test-explorer.png)
![Test Results Explorer](docs/screenshots/test-explorer_1.png)

---

### Auto-Analysis

Repeated failures are automatically matched and re-tagged based on previous investigations.

![Auto-Analysis](docs/screenshots/auto-analysis.png)

---

### Quarantine System

Flag flaky tests to suppress noise; quarantine entries auto-expire after 90 days.

![Quarantine System](docs/screenshots/quarantine.png)

---

### Product Lane Overview

Top-level view of all test execution lanes grouped by product, showing live pass rates and health status.

![Product Lane Overview](docs/screenshots/product-lanes.png)

---

### Also included

- Test Relations & Investigated Test table
- Public Dashboard Sharing
- Role-based access (admin / operator / viewer)
- User management with admin approval workflow
- Email notifications (build completion, test assignments)
- API token authentication
- Audit logging
- Swagger API docs at `/api-docs`

## Configuration

### Server / DB

| Key        | Description                                               | Default                       |
| ---------- | --------------------------------------------------------- | ----------------------------- |
| `DBHost`   | MongoDB connection string (env var overrides config file) | `mongodb://localhost/ureport` |
| `PORT`     | HTTP port the server listens on                           | `4100`                        |
| `NODE_ENV` | Runtime environment (`dev` / `production` / `docker`)     | `dev`                         |

**Development:** edit `config/dev.json`.

**Production:** set `NODE_ENV=production` and supply `DBHost` as an environment variable (or edit `config/production.json`). In production the server runs as a cluster (2–4 workers).

**Docker:** `NODE_ENV=docker` is set automatically by `docker/docker-compose.yml`. It uses `config/docker.json` which points to the bundled MongoDB service.

### Cache

By default the server uses an **in-process cache** (`node-cache`) — no setup needed. This is fine for single-instance deployments. For multi-instance or production setups, point all nodes at a shared Redis or AWS ElastiCache (Valkey) instance.

**Option A — Redis / Valkey URL** (simplest):

| Variable     | Example                   | Notes                                           |
| ------------ | ------------------------- | ----------------------------------------------- |
| `REDIS_URL`  | `redis://localhost:6379`  | Standard Redis URL                              |
| `VALKEY_URL` | `valkey://localhost:6379` | Valkey URL (converted internally to `redis://`) |

Set one of these as an environment variable or in `.env` (Docker) / `config/dev.json` (bare metal).

**Option B — AWS ElastiCache (Valkey) with IAM auth**:

| Variable                   | Description                                      |
| -------------------------- | ------------------------------------------------ |
| `VALKEY_PRIMARY_ENDPOINT`  | ElastiCache primary endpoint hostname            |
| `VALKEY_USER`              | IAM-enabled Valkey user                          |
| `VALKEY_REPLICATION_GROUP` | Replication group ID (used in SigV4 token)       |
| `AWS_REGION`               | AWS region (default: `us-east-1`) — env var only |

`VALKEY_PRIMARY_ENDPOINT`, `VALKEY_USER`, and `VALKEY_REPLICATION_GROUP` can be set as environment variables or in `.env` (Docker) / `config/production.json` (bare metal). `AWS_REGION` must be an environment variable.

When all three Valkey vars are set, the server authenticates via SigV4 presigned tokens and rotates them automatically every 12 minutes.

**Fallback:** if none of the above are configured, the server logs `No cache configured, using node-cache` and continues with the in-process cache.

---

### Seed / init credentials

These env vars are read by `initialize.js` on first run when the DB is empty:

| Variable         | Default             |
| ---------------- | ------------------- |
| `ADMIN_EMAIL`    | `admin@example.com` |
| `ADMIN_PASSWORD` | `changeme`          |
| `DEMO_PASSWORD`  | `1234`              |

**Docker:** set them in `.env` (copy from `.env.example`) before the first `docker compose -f docker/docker-compose.yml up`.

**Bare metal:** defaults apply automatically — no extra config needed. To override, export the env vars before running `npm run initialize`.

## Sending Test Data

**Official reporters:**

- [ureport-playwright-reporter](https://www.npmjs.com/package/ureport-playwright-reporter) — Playwright
- [ureport-jest-reporter](https://www.npmjs.com/package/ureport-jest-reporter) — Jest
- [ureport-pytest-reporter](https://pypi.org/project/ureport-pytest-reporter/) — pytest

Or POST directly to the REST API — see the interactive reference at `http://your-server:port/api-docs`.

## API Documentation

Once the server is running, the full Swagger UI is available at:

```
http://your-server:your-port/api-docs
```

Most endpoints require either a session cookie (browser login) or an `Authorization: Bearer <token>` header (API token).

## npm Scripts

| Script               | Description                                                                  |
| -------------------- | ---------------------------------------------------------------------------- |
| `npm start`          | Start the server                                                             |
| `npm run initialize` | Seed the database (admin + demo users, system settings, dashboard templates) |

## License

The core platform is [MIT licensed](./LICENSE).
Premium plugins are distributed under a [separate proprietary license](./PLUGINS_LICENSE).

## 💼 Need help?

Need custom integration, enterprise deployment, or dedicated support?
→ [Get in touch](mailto:[ureportlab@gmail.com])
