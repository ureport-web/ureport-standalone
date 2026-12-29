---
sidebar_position: 11
title: Troubleshooting
description: Fix common UReport issues — tests not appearing, missing relation filters, API errors, login and session problems, email not sending, cache and display problems.
---

# Troubleshooting

Solutions to common issues. If the problem is with a specific feature, the feature page has its own details: [Auto-Heal](./auto-heal.md), [ureport-agent](./ureport-agent.md#troubleshooting), [Notifications](./notifications.md), [Quarantine](./quarantine.md).

---

## Common Issues

### Deploy fails with `MongoParseError: URI malformed, cannot be parsed`

The bundled MongoDB driver (mongoose 5.13 / driver 3.7) parses connection strings with
Node's legacy `url.parse()`. Node 23+ throws for the multi-host URI the driver builds
from a `mongodb+srv://` address (the stack points at `mongodb/.../core/uri_parser.js`),
so the server crashes during startup on hosts that default to the newest Node.

**Fix:** run **Node 22**. The repository pins it — `engines.node` is `22.x`,
`.node-version` / `.nvmrc` say `22.22.3`, and the Docker image is Node 22. On Render,
check the deploy log for `Using Node.js version ... via .../package.json`; the pinned
`engines` field now selects Node 22, and the `NODE_VERSION` environment variable
(e.g. `22.22.3`) overrides it if needed. Upgrading mongoose to a driver that uses the
WHATWG URL API is the long-term fix.


### Tests Not Appearing

UReport receives results in three steps: create a build, submit tests to it, then finalize the build (see [Getting Started](./getting-started.md)). Work through them in order.

1. **Verify the build was created** — `POST /api/build` must return a document with an `_id`. The required fields are `product`, `type` and `build` (the build number from your CI, as a number):
   ```json
   {
     "_id": "65abc123def456789",
     "product": "MyApp",
     "type": "API",
     "build": 128
   }
   ```
   A missing field returns `400` with `Product is mandatory`, `Type is mandatory` or `Build is mandatory`. If a `browser` value is sent, it must contain a known browser name (for example `chrome` or `firefox`).

2. **Check the `build` field in test submissions** — every test sent to `POST /api/test/multi` must carry the `_id` from step 1 in its `build` field (not `build_id`), plus `uid`, `name` and `status`. `status` must be one of `PASS`, `FAIL`, `SKIP`, `WARNING`, `RERUN_PASS`, `RERUN_FAIL`, `RERUN_SKIP`.

3. **Read the submission response** — a healthy call returns `{"state": "Success", "provided": 50, "saved": 50}`. If `saved` is lower than `provided`, the state reads `Partial Success, you might have missing fields in your paylaod, not all tests are saved` (sic): the missing tests failed validation, usually a wrong `status` or a missing `uid`, `name` or `build`. More than 100 tests in one call is refused with `Due to performance reason, please only send 100 tests at a time.` — send batches.

4. **Finalize the build** — call `POST /api/build/status/calculate/{buildId}` once all tests are in. Until then the build's totals are not calculated, and nothing that reacts to a finished build ([quarantine](./quarantine.md), [notifications](./notifications.md), [auto-triage](./auto-triage.md), [auto-heal](./auto-heal.md)) runs. Reporter packages do all three steps for you.

5. **Verify product lane selection** — confirm you've selected the correct Product and Type in the filter, or the right [preset](./administration.md#presets). Example: results sent as `MyApp / API` do not show under a `MyApp / UI` selection.

6. **Check the date range** — ensure the date range filter includes the time when tests were submitted. Some history lookups only go back as far as **Analysis Since Days** under **Settings → General**.

7. **Check your permissions** — a token or account with the **Viewer** role gets `403 You don't have permission to perform this action` when creating builds or tests. Use an **Operator** or **Admin** account to create the token (see [Roles](./administration.md#roles)).

---

### Dashboard Widgets Show "No Data"

- **Filter mismatch** — verify the Product Lane selection matches your data; check date range includes your test executions; confirm status filters aren't excluding all results.
- **Widget configuration** — verify the widget's product lane settings and ensure relation filters match your data. See [Dashboards](./dashboards.md).

---

### Test Relations Not Appearing in Filters

Relation data (components, teams, tags, customs) lives in a separate **TestRelation** record — not on the test result itself. Two ways to supply it:

**Option A — `POST /api/test_relation` (recommended)**

```json
{
  "uid": "my-test-uid",
  "product": "MyApp",
  "type": "API",
  "components": [{"name": "Login"}],
  "teams": [{"name": "Frontend"}],
  "tags": [{"name": "smoke"}],
  "customs": {"Browser": ["Chrome"], "OS": ["Windows"]}
}
```

The record is matched on `uid` (plus `product` and `type` when given) and created or updated, so sending it again is safe.

**Option B — `test.info` inline (overrides TestRelation in the UI)**

Include `tags`, `teams`, `components`, or custom keys inside the test's `info` field. In the UI these take precedence over TestRelation values when present:

```json
{
  "build": "65abc123def456789",
  "uid": "login-valid-credentials",
  "name": "MyTest",
  "status": "PASS",
  "info": {
    "tags": ["smoke"],
    "teams": ["Frontend"],
    "components": ["Login"],
    "Browser": "Chrome"
  }
}
```

:::warning[Top-level relation fields are ignored]
Do not pass `components`, `teams`, or `tags` as top-level fields in the test POST body — the Test model has no such fields and they will be silently ignored.
:::

After submitting relation data, also add the relation dimension to **Settings → Product lanes →** the lane **→ Relations Filter Settings** so it appears in the UI filter panel. See [Relations Filters](./administration.md#relations-filters).

---

### Custom Relation Dimensions Not Showing in Filter Panel

Custom dimensions (e.g. Browser, OS, Priority) come from `TestRelation.customs` or from arbitrary keys in `test.info`.

1. **Verify data is present** — check that a TestRelation record for this product/type contains the custom key in `customs`, or that a test result has the key in `info`.
2. **Add to Product Lane Settings** — go to **Settings → Product lanes →** the lane **→ Relations Filter Settings** and add the key name (e.g. `Browser`) as a default filter.

---

### A Feature Is Missing From the Menu

- **Auto Heal** and **My Agent** appear only for Admin and Operator users, and only when the **Auto-Triage** and **Auto-Heal** plugins are installed and your licence includes them. An admin can check **Administration → Plugin Center**.
- **Audit Log** needs a licence that includes the audit log; **Settings**, **Users**, **Data Management** and **Plugin Center** are admin-only.
- **Insights** appears only when at least one insight area is available to you, and Community licences are limited to periods of 31 days; a longer range returns `Periods longer than 31 days need a Team plan or above`.
- Export buttons show a lock when the licence has no export feature. See [Seat limits](./installation.md#seat-limits).

---

## Performance Issues

### Dashboard Loading Slowly

- **Reduce date range** — large date ranges load more data; try limiting to last 7–14 days.
- **Reduce widget count** — too many widgets on one dashboard can slow loading; consider splitting into multiple dashboards.
- **Use specific filters** — apply product lane filters to reduce the data set being queried.
- **Share the cache** — with several server instances, configure Redis so every instance reuses cached results. See [Redis caching](./installation.md#does-ureport-support-redis-for-caching).

### Launches Page Slow with Many Tests

- **Use pagination** — the list offers 15, 30 or 50 rows per page; use a smaller page size instead of scrolling a huge list.
- **Apply filters first** — filter by status, team, or component before loading all data.
- **Try Tree View** — Tree View can be more efficient for large test suites with hierarchical organisation.

### Database Growing Too Large

Use **Administration → Data Management** to see storage per collection and to purge old builds, strip test steps from old results, or remove a retired lane. See [Data Management](./administration.md#data-management).

---

## Integration Problems

### API Returns 401 Unauthorized

UReport supports two authentication methods:

**API Token (recommended for CI/scripts)**

Generate a personal API token: **Account → API token → Generate token**. Include in every request:

```
Authorization: Bearer <your-api-token>
```

The messages tell you what is wrong:

| Response | Meaning |
|---|---|
| `Invalid or expired API token.` | The token was revoked or regenerated (a new token replaces the old one), mistyped, or its user is not *active* |
| `You need to login first!` | No `Authorization` header and no session cookie. A request without credentials is redirected to `/api/unauthorized`, which answers `401` |
| `Signed out — another login was detected.` (`code: SESSION_TERMINATED`) | A browser session was ended because the same user logged in somewhere else. Log in again. API tokens are not affected |

**Session Cookie (browser / interactive)**

Call `POST /api/login` with `username` and `password`. The response returns a `sessionId`. Send it as a cookie in subsequent requests:

```
Cookie: connect.sid=<sessionId>
```

:::info[Use a token in pipelines]
For automated pipelines pushing test results, API token + `Authorization: Bearer` is the cleanest approach — sessions are limited to one per user, so a script logging in with a person's account will sign that person out. Reporter plugins handle the header automatically when you provide the token (`apiToken`) in the config.
:::

### API Returns 403 Forbidden

| Message | Cause |
|---|---|
| `You don't have permission to perform this action` | The account's role is too low for this call. Creating builds and tests needs Operator; deleting and settings need Admin ([Roles](./administration.md#roles)) |
| `Account not active. Please contact administrator.` | The account is still *pending* (waiting for approval or email confirmation) or was rejected |
| `User seat limit reached` | Creating or approving a user would exceed the licence seats (5 on Community) |
| `Demo mode: write operations are disabled.` | The server is running as a read-only demo (`UREPORT_IS_DEMO=true`) |

### API Returns 400 Bad Request

Check the response body for specific error messages about which fields are invalid.

**Required fields for builds:**
- `product` (string, required)
- `type` (string, required)
- `build` (number, required)

**Required fields for tests:**
- `build` (string, required — the build's `_id`)
- `uid` (string, required)
- `name` (string, required)
- `status` (string, required — one of the statuses listed above)

### API Returns 429 Too Many Requests

The server limits requests per client IP over 15 minutes: 200 logins, 5 password-reset requests, 120 shared-dashboard calls and 2000 other API calls. A CI farm behind one NAT address shares the allowance — reduce request volume (send up to 100 tests per call instead of one per call) or contact your admin. Behind a proxy, make sure the real client address is forwarded (see [Installation](./installation.md#behind-a-reverse-proxy)); otherwise every user looks like the proxy.

### An Auto-Heal Signal Stays "Pending"

Signals created by the [auto-trigger](./auto-heal.md#auto-trigger) in agent mode start as `pending` and go only to a **global agent**. The server hands one over when that agent connects or finishes its current job, so an agent that is connected and idle may not pick it up until then.

Check, in this order:

1. Is a **global agent** connected? Open **My Agent → Global agents**. A personal agent never receives automatic signals (see [ureport-agent](./ureport-agent.md)).
2. Restart the global agent. On reconnect the server re-sends every signal still `pending` or `queued`.
3. Is the global line full? At most 20 signals can wait for the global agent. Delete stale ones on the **Signals** tab.

*Example:* the nightly `checkout-service` / `nightly-regression` build ends at 02:00 and creates 3 signals. The global agent was started the day before and sits idle, so the signals stay `pending` until it restarts or runs another job.

### Emails Are Not Sent

1. **Run Test rule** — in the rule editor, [Test rule](./notifications.md#test-a-rule-before-you-rely-on-it) shows whether the rule matches the latest builds, and warns about recipients without an email address. If it says the rule would have fired, the problem is email delivery (the steps below). If not, fix the rule.
2. **Check that email is configured** — `GET /api/version` returns `"smtpConfigured": true` only when a sender address and password are saved. Configure them under **Settings → Integrations → Email Notification** (needs a licence that includes notifications).
3. **Gmail needs an app password**, not your account password. See [Email Setup](./notifications.md#email-setup).
4. **Fill in the Frontend URL** — without it the email has no "View Results" link.
5. **Look at the server log** — `log/app.log` records `[notifications] Email not configured, skipping build notification email` and send errors.
6. **Registration emails** — new users who never received the confirmation email stay *pending*; an admin can approve them on the **Users** page.

### Cache or Redis Problems

`GET /api/version` shows `cache.mode` (`node-cache`, `redis-url` or `valkey-iam`) and `cache.connected`. If you configured Redis but `cache.mode` is `node-cache`, the variable is not reaching the server process (check `REDIS_URL` / `VALKEY_URL` and that you restarted). If `cache.connected` is `false`, the server cannot reach Redis — check host, port and network rules. See [Installation](./installation.md#does-ureport-support-redis-for-caching).

---

## Login and Account Problems

### I Cannot Log In

- **`Invalid username or password`** — wrong credentials. The seeded `demo` user is refused on every non-demo instance, with the same message.
- **`Account not active. Please contact administrator.`** — the account is *pending* or *rejected*. An admin approves pending users on **Administration → Users**.
- **Login succeeds but you land on the login page again** — in production the session cookie is `Secure`, so the browser drops it over plain HTTP. Serve UReport over HTTPS, and make sure a reverse proxy sends `X-Forwarded-Proto`. See [Installation](./installation.md#behind-a-reverse-proxy).
- **Too many attempts** — login is limited to 200 per 15 minutes per IP.

### I Forgot the Admin Password

Use **Forgot password** on the login page if email is configured. If not, another admin can set a new password in **Users → Edit → Reset Password**. If you are the only admin and email is not configured, the password cannot be reset from the UI. Seed values such as `ADMIN_PASSWORD` apply only to an empty database, so plan a second admin account in advance.

### `initialize` Refuses to Create the Admin

In production (`NODE_ENV=production`) `npm run initialize` stops with `Refusing to create admin, operator with the default password in production` when `ADMIN_PASSWORD` is unset or `changeme`. Set `ADMIN_PASSWORD` (and optionally `OPERATOR_PASSWORD`) and run it again.

---

## Display Issues

### Charts Not Rendering Correctly

- **Refresh the page** — a simple refresh often resolves transient rendering issues.
- **Clear browser cache** — clear cache and reload to get latest assets.
- **Check widget size** — some charts need minimum dimensions; try resizing the widget larger.

### Theme Colours Look Wrong

1. Open the left navigation and check the **Light / Dark** theme selector. It is hidden while the navigation is collapsed. The choice is saved in your browser.
2. Clear browser cache to ensure latest styles are loaded.
3. Check browser extensions — dark mode extensions can interfere with the app's theme.

### The Site Shows a Landing Page Instead of the App

The application is served under `/nextgen/` — for example `http://localhost:8080/nextgen/`. The root address shows the landing page. Bookmark the `/nextgen/` address.

---

## Getting Help

**Reporting a bug** — include:
- Steps to reproduce
- Expected vs actual behaviour
- Browser and OS information
- The UReport version (`GET /api/version`) and the relevant lines from `log/app.log`
- Screenshots if applicable

**Requesting a feature** — describe:
- The problem you're trying to solve
- Your proposed solution
- How it would benefit your workflow

---

← [Administration](./administration.md)
