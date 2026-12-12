---
sidebar_position: 10
title: Administration
description: Administer UReport — manage users and roles, product lane settings, presets, relation filters, custom states, system settings, data purging, audit log and plugins.
---

# Administration

Configure system settings, manage users, and set up product lane configurations.

Admins find everything in the **Administration** group of the left navigation:

| Page | What it is for | Who sees it |
|---|---|---|
| **Settings** | System settings, integrations, security, global issue types, product lane settings and presets, licence | Admin |
| **Users** | Approve, create, edit and delete accounts | Admin |
| **Audit Log** | Who changed what, with filters by user, entity type and date | Admin, when the licence includes the audit log |
| **Data Management** | Storage size per collection and tools to purge old data | Admin |
| **Plugin Center** | Install and update the Auto-Triage, Auto-Heal, Notifications and SSO plugins | Admin |
| **My Agent** | Connect [ureport-agent](./ureport-agent.md); admins also manage global agents here | Admin and Operator, when the Auto-Heal plugin is installed and licensed |

---

## Product Lane Settings

A **product lane** is one product and type combination (for example `checkout-service / nightly-regression`) — see [Product Lanes](./getting-started.md#product-lanes). Product Lane Settings customise the investigation workflow, filtering options and automation for each lane.

Go to **Settings → Product lanes → Create setting** (or the pencil icon on an existing row). Pick the **Product** and **Type** from the lanes UReport already knows, add an optional description, and fill in the sections below. Each section header says what it controls:

| Section | What it controls |
|---|---|
| **Investigated Settings** | Shared product lanes, issue types and custom states for [triage](./test-analysis.md#triage) |
| **Relations Filter Settings** | Default filters and group filters |
| **Quarantine** | [Quarantine](./quarantine.md#quarantine-rules) rules (save the lane first) |
| **Notification** | [Notification](./notifications.md#managing-rules) rules (save the lane first) |
| **Auto-Triage** | Turn [auto-triage](./auto-triage.md) on for the lane, source age limit, review TTL |
| **Auto-Heal** | [Auto-heal](./auto-heal.md) dispatch, scopes, criteria, exclusions, limits |
| **Default Framework** | Which run command preset is pre-selected in a test's **Run** tab |

:::tip[Example]
You run `checkout-service / nightly-regression` and `checkout-service / smoke`. Only the nightly lane should open quarantine and auto-heal; the smoke lane should just notify. Create one setting per lane and enable only what each needs.
:::

### Issue Types

Issue types are categories used when investigating test failures — labels like **Defect**, **Automation Issue**, or **Environment** that describe *why* a test failed. They appear when you open a failing test and click **Investigate**. They are what [insights](./insights.md) and the [failure lifecycle](./failure-lifecycle.md) report on, so a consistent set matters.

Issue types are configured at two levels:

**1. Global Issue Types (System Settings)** — defined once, available system-wide. Go to **Settings → Issue types**. Click **Add issue type** and set a Key, Label, Icon and Color, then **Save issue types**.

**2. Product Lane Issue Types** — each lane selects which global types to expose in its investigation dropdown. Edit a Product Lane → **Investigated Settings** → move types from **Available** to **Selected**. **Add new type** there opens the same *Create Issue Type* dialog and adds the new type to the global list, from where you can move it to **Selected**.

If a lane has no types selected, the investigation dropdown falls back to two defaults:

| Type | When to use |
|---|---|
| **Defect** | A product bug caused the failure — a real regression |
| **Automation Issue** | The test itself is broken (selector, timing, test-code bug), not the product |

:::tip[Keep global types generic]
Keep global issue types generic (Defect, Automation Issue, Environment) and add product-specific types at the Product Lane level. Example: a payments lane can add **Gateway Outage** without every other lane seeing it.
:::

**Shared product lanes** (also under Investigated Settings) make investigations from other lanes count in this one. Use it when two lanes run the same suite, for example the same tests on staging and on production-like data: a failure triaged once on the first lane is then known on the second.

### Relations Filters

Relations tag a test with *components*, *teams*, *tags* or any custom dimension so you can filter and group results — for example "show only failures owned by the Payments team". Relation data comes from two sources merged at analysis time:

| Source | Field | Type | Notes |
|---|---|---|---|
| TestRelation | `components` | Array of `{name}` objects | e.g. `[{"name":"Authentication"}]` |
| TestRelation | `teams` | Array of `{name}` objects | e.g. `[{"name":"UI Team"}]` |
| TestRelation | `tags` | Array of `{name}` objects | e.g. `[{"name":"smoke"}]` |
| TestRelation | `customs` | Object — string keys, array-of-string values | Each key becomes its own dimension |
| Test.info | `tags / teams / components` | Array of strings | **Overrides** TestRelation values when present |
| Test.info | any other key | String or array | Merged into custom dimensions alongside `TestRelation.customs` |

If no TestRelation record exists for a test, `test.info` is the sole source of relation data. Reporters can send both; see [Getting Started](./getting-started.md) and [Test Relations Not Appearing in Filters](./troubleshooting.md#test-relations-not-appearing-in-filters).

Relations Filters appear in two places in the UI:
- **Launches toolbar** — filter panel narrows the visible test list by component, team, tag, or custom key values (see [Test Analysis](./test-analysis.md#test-relations))
- **Dashboard widgets** — the "Group By" dropdown in relation-based [dashboard](./dashboards.md) widgets such as Treemap and Heatmap

Two types of filters per Product Lane, both under **Relations Filter Settings**:

**Default Filters** — plain relation dimension names. Add the key exactly as it appears in the data: `components`, `teams`, `tags`, any `customs` key (e.g. `Browser`, `OS`, `Environment`). A dimension that is not added here is not offered in the filter panel.

**Group Filters** — custom filters that bucket relation values into named categories. Choose a base dimension (e.g. `teams`), then define groups that map values to category names. Useful when you have many teams or components and want to analyse at a higher level.

**Example — Team Group Filter:**

| Group | Values |
|---|---|
| Frontend | UI Team, Web Team, Mobile Team |
| Backend | API Team, Database Team, Services Team |
| QA | Manual QA, Automation QA |

:::warning[Match values exactly]
Values in Group Filters must match exactly — including casing — with values stored in the TestRelation records.
:::

**Creating a Group Filter:**

1. Settings → Product lanes → edit the desired lane
2. In **Relations Filter Settings**, click **Create group filter**
3. Enter **Filter Name** and **Base Relation Type** (components, teams, tags, or a custom key)
4. Add groups: **Category Name** + **Values** (type a value and press Enter to add each one)
5. Click **Create**, then **Save** the lane — the filter appears as a filtering option in Launches and dashboard widgets

### Auto-Heal

The **Auto-Heal** section of a lane decides whether failing tests in that product/type get AI repair signals after each build, and which ones. To open it, go to **Settings → Product lanes**, edit the lane, and scroll to **Auto-Heal**. It is split into blocks: **Dispatch**, **Lanes**, **Which failures to heal**, **Exclusions**, **Additional instructions** (external mode) and **Max signals per analysis**. All settings are described in [Auto-Heal](./auto-heal.md#auto-trigger). It needs the Auto-Triage and Auto-Heal plugins and a connected [ureport-agent](./ureport-agent.md) (agent mode).

**Exclusions** keep tests from ever opening a signal, which is how you stop auto-heal spending effort on tests it cannot fix:

- A rule looks at the **error message**, the **test UID** or the **file / path**, and can cover every lane of the product and type or one lane.
- Every rule has a reason and an optional expiry. Rules added with the same reason are grouped in the list, which also has search and filters once it grows.
- Rules save as soon as you add them, separately from the lane's **Save** button, and a new lane has to be saved before it can have exclusions.
- A single failing test can be excluded from its detail panel with **Exclude from auto-heal**.
- Only an admin can create rules that match many tests; any user can exclude one test by UID.

See [Exclusion rules](./auto-heal.md#exclusion-rules) for the match options, limits and permissions.

### Custom States

Custom states are admin-configured labels for failures that don't fit standard issue types — e.g. "Blocked by dependency", "Won't Fix", "Under investigation". Example: a login test fails for a week because another team's service is down; link it to **Blocked by dependency** instead of calling it a Defect, so your defect count stays honest.

Custom states belong to a **product lane**. Go to **Settings → Product lanes**, edit the lane, and in **Investigated Settings** click **Add custom state**. Each state has:

| Field | Notes |
|---|---|
| **Label** | What users see, e.g. "Blocked by dependency" |
| **Key** | Used internally; generated from the label when left blank |
| **Colour** | Badge colour |
| **Time to Live (Days)** | 1 to 365. After this many days the state stops applying, so a "blocked" label does not outlive the block |

Users then pick **Link as Custom State** on a failing test (see [Test Analysis](./test-analysis.md#custom-states)).

---

## System Settings

Go to **Settings** (admin only) to configure global settings. Each tab has its own **Save** button.

### Analysis Settings

On the **General** tab:

| Setting | Description |
|---|---|
| **Analysis Since Days** (Advanced Analysis card) | 1–365 days, default 30 (a freshly initialised instance is seeded with 180) — how many days of history analysis looks at, for example when counting how often a failure occurred |
| **Default Compare By Strategy** | How a triaged test is matched against other failing tests by default. See [How to Triage](./test-analysis.md#how-to-triage) |
| **Allow Compare By Selection** | Lets users override the compare strategy per triaged test |
| **Run Frameworks** | Command presets for the **Run** tab in test detail, so a user can copy a ready-to-run command (for example `npx playwright test {file} --grep "{name}"`). **Load default frameworks** adds presets for Playwright, Jest, Cypress, Mocha, WebdriverIO, Cucumber, pytest, RSpec, Go and TestNG |

:::tip[Pick a window that matches your cadence]
Nightly suites that run once a day are well covered by 30 days. A weekly regression needs 60 or more, or its history looks empty.
:::

### Integration Settings

On the **Integrations** tab:

| Card | Setting | Description |
|---|---|---|
| **Issue Tracker** | **Issue Tracking URL** | Base URL of your tracker. UReport appends the ticket number to build a clickable link when users enter a tracking ticket during triage. JIRA / YouTrack: host only (`https://co.atlassian.net`). Linear: host plus workspace (`https://linear.app/my-team`). GitHub / GitLab / Shortcut: the full issues path (`https://github.com/owner/repo/issues/`) |
| **Email Notification** | Provider, sender, password, **Frontend URL** | See [Notification Settings](#notification-settings) |
| **AI Integration** | **AI Provider**, API key, model, base URL, **Test connection** | Provider for [AI analysis](./ai-analysis.md#setup): AWS Bedrock (Claude), Claude (Anthropic), OpenAI, Ollama (Local) or Gemini (Google). Credentials are write-only: the page shows *Configured* and a **Change** button, never the stored value |

### Notification Settings

The **Email Notification** card on the **Integrations** tab holds the mail setup used for [Notifications](./notifications.md) and for registration and password-reset emails: **Email Provider** (Gmail, Outlook / Office 365 or Custom SMTP), **Sender Address**, **Password / App Password**, and for Custom SMTP the **SMTP Host**, **Port** and **TLS** switch. **Frontend URL** is the public address of your UReport, including `/nextgen`, used for links in emails. The card is disabled without a licence that includes notifications. Full steps are in [Email Setup](./notifications.md#email-setup).

### Global Issue Types

Define system-wide issue categories available to all product lanes under **Settings → Issue types**. Set icons and colors per type. See [Issue Types](#issue-types).

### Security Settings

On the **Security** tab:

| Card | Description |
|---|---|
| **Audit Log Retention** | 7–3650 days. Audit records older than this are purged automatically; a change takes effect within about a minute. Shown when the licence includes the audit log. |
| **Single Sign-On** | Add identity providers so users can log in through them. Needs the SSO plugin and a licence that includes SSO. |

### License

The **License** tab shows your plan, seats, licensee and expiry, and takes a licence key (**Save license key**). Without a key the instance runs on the **Community** plan with 5 seats. Seats count *active* users; creating or approving a user past the limit is refused with `User seat limit reached`.

---

## User Management

Go to **Administration → Users** (admin only) to manage accounts. Use the search box to find a user, and the **All users** and **Pending** tabs to separate active from waiting accounts.

### Roles

| Role | Permissions | Use case |
|---|---|---|
| **Admin** | Full access to all features, settings, and user management; can delete builds, tests and investigations | System administrators, team leads |
| **Operator** | Create and update tests, builds, assignments, investigations and relations; create, edit and delete their own dashboards; view the user list. Cannot open Settings, Users or Data Management | QA engineers, developers |
| **Viewer** | View dashboards, builds, tests and investigations (read-only); manage their own profile and favourites | Stakeholders, managers |

Pushing test results needs at least the **Operator** role, because creating builds and tests is a write. Create the API token for your CI from an operator account.

### User Actions

| Action | Description |
|---|---|
| **Approve / Reject** | On the **Pending** tab, activate or reject self-registered users. Approving is refused when the seat limit is reached |
| **Edit** | Change display name, email, position and role. The edit dialog also has **Reset Password** |
| **Delete** | Permanently remove a user |
| **Create user** | Add a user directly as admin; the account is active at once and skips self-registration |

A rejected user cannot log in and the account keeps the status *rejected*; there is no separate "deactivate" action, so delete the account to remove access completely.

### Self-Registration

Users register at `/signup`. All self-registered users are created with **Viewer** role and **pending** status — they cannot log in until an admin explicitly approves them. Login for a pending account returns `Account not active. Please contact administrator.`

There is no config flag to disable signup. To create accounts without self-registration, use **Users → Create user** directly as an admin.

With email configured (a sender address and a password stored in the Email Notification card), users confirm their email address through a link that is valid for 24 hours and are activated without admin approval.

:::info[Password reset]
Users reset their own password with **Forgot password** on the login page, which needs email configured. Without email, an admin sets a new password in **Users → Edit → Reset Password**. Accounts created through SSO have no local password and are told to reset it at their identity provider.
:::

---

## Permissions & Security

| Feature | Description |
|---|---|
| **Role-based access control** | Feature-level permissions enforced by role on the server (see [Roles](#roles)) |
| **API endpoint security** | `/api/*` endpoints require authentication: a browser session or an API token. Shared dashboard links use their own share token |
| **Session management** | Session cookie for browsers (7 days); a new login ends the user's other sessions. `Authorization: Bearer <api-token>` for API calls |
| **Rate limiting** | Per client IP, per 15 minutes: login 200 (30 in demo mode), forgot/reset password 5, shared-link endpoints 120, all other `/api` calls 2000. Over the limit the server answers `429` |
| **Audit log** | Role changes, deletions, logins and other changes are recorded and visible to admins |

---

## Presets

A **Preset** is a named, saved set of product-lane filter combinations. Instead of manually adding lanes one by one each time you open the product-lane selector, save a multi-lane view as a preset and reload it in one click.

Presets are especially useful for cross-browser or cross-environment comparisons you run regularly — e.g. a preset called "All Browsers" that always adds Chrome, Firefox, and Safari lanes at once.

### Creating a Preset

1. Go to **Settings → Product lanes → Lane Presets** (admin only)
2. Click **New preset** — enter a name and optional description
3. Select lanes with the dropdowns and click **Add lane**. A lane is a combination of:

| Dimension | Notes |
|---|---|
| product | Required per lane |
| type | Required per lane |
| version | Optional |
| browser | Optional |
| platform | Optional |
| platform_version | Optional |
| team | Optional |
| stage | Optional |
| device | Optional |

4. All lanes in a preset must share the **same product and type**; the server rejects a preset that mixes them ("All lanes must share the same product and type"). The UI also checks that each lane exists in UReport before adding it, and rejects an entry that matches multiple lanes or none.
5. Click **Save**

Only admins can create, edit or delete presets; everyone can use them.

### Using a Preset

Open the **product-lane selector** (available in the Launches page and the widget editor). In the selector dropdown, choose from the **Presets** list. All lanes defined in the preset are instantly applied, replacing any currently selected lanes.

:::info[Applying replaces the selection]
Applying a preset replaces the current lane selection. To keep existing lanes, add them individually before or after applying a preset.
:::

---

## Export & Import

Exports are part of the licence: without a licence that includes **export**, the export controls show a lock and an upgrade hint.

### CSV Export

Export test execution data from the **Launches page**:

1. Go to Launches and apply your desired filters
2. Open the **Export options** menu in the toolbar and choose **Export as CSV**
3. Select which columns to include and their order
4. Click Export to download

CSV includes: test execution data, investigation reports, build history, relation metadata, custom dimensions. The same menu has **Latest Build Report (PDF)**, and **Build History Report (PDF)**. For a stand-up text, use **Copy as text** in the Summary view.

### PDF Export

Export dashboard snapshots from the **Dashboards** page:

1. Open the dashboard
2. Click **Export PDF**

PDF captures the current widget layout and data. Individual widget exports are also supported.

---

## Data Management

**Administration → Data Management** (admin only) shows the on-disk size of the builds and tests collections and includes a **Purge Estimator** so you can see how much space a clean-up frees before you run it. Three tools:

| Tool | What it does | Example |
|---|---|---|
| **Old Builds** | Deletes builds and their tests started before a date | Remove everything older than 12 months |
| **Strip Test Steps** | Removes step logs (setup, body, teardown) from the tests of builds before a date, as a background job. The test rows (result, duration, error message, stack trace) and the builds stay, and builds marked as kept are never touched | Keep a year of results but drop step detail after 90 days |
| **Product Lane** | Deletes all builds and tests of one product and type | Retire a lane that no longer runs |

Always click **Estimate** first, and check the database size afterwards: the figures are estimates for planning (the step estimate comes from a random sample and can be off by up to about half). Purges cannot be undone. [Data retention](#data-retention) does the same as Strip Test Steps automatically, as its first level, when it is on.

### How a purge runs

A purge (Old Builds, Product Lane, or **Purge** in the menu of a lane card on the Product Lanes page) runs as a background job, so the page does not wait for it and a big purge does not load the database all at once.

- **Tests first, the build last.** The tests of a build are deleted in small batches, then the build record. If a purge is stopped, the builds that are left still have their tests and can be purged again.
- **It adapts to the database.** The batch size grows while the database is fast and shrinks when it is slow, with a pause between batches.
- **You see the progress.** A progress bar shows the builds and tests deleted so far and the speed (tests per second). It comes back after a page refresh, for any admin who opens the page, and the job continues if the server restarts.
- **Cancel** stops the job before its next batch. What is already deleted stays deleted.
- **Strip Test Steps runs the same way** (small batches, pauses, progress after a refresh, Cancel), but nothing is deleted: each finished build is marked "steps removed", so a second run only looks at builds not done yet. Only one such job runs at a time.
- **One purge per lane.** Starting a second purge of a lane that is already being purged is refused.
- **Finished jobs** stay listed for 7 days. Starting a purge and finishing it are both written to the [audit log](#audit-log-and-plugins).

Example: you purge a lane of 50,000 tests. The page answers at once and shows "Purging... 12,400 / 50,000 tests, 820 tests per second". You close the tab, open it ten minutes later, and the bar shows the job at 83%.

---

## Data Retention

Data retention keeps the database under a size limit by removing old test data, the cheapest loss first, slowly, oldest first, in the background. It is a licensed plugin (feature `data-retention`) and is **off** until the server is started with `UREPORT_AUTO_CLEANUP_ENABLED=true`. Admins set it up under **Administration → Data retention**. It only ever touches builds and tests.

**Example.** Your database is 190 GB and you set the limit to 200 GB. Every night at 01:00 (in the time zone you chose) retention checks the size. At 90% (180 GB) or more it first takes the **steps** out of the tests of builds older than 30 days (on the data we measured the steps were about 95% of the bytes of a test; this depends on whether your reporter sends steps for passing tests too; the test rows with their status, duration and error message stay), oldest first, a few GB a night, and stops the moment the database is under 90%. Only if that is not enough does it delete the tests of builds older than 90 days. Build records stay, with their totals and pass rate, so trend charts keep working.

### What it deletes

| Level | What | Older than | Default |
|---|---|---|---|
| 0 | The **steps** (setup, body, teardown) of the tests of a build. The test rows stay with status, duration, error message and history; the build is marked "steps removed". | `steps_days` | 30 days (not above `tests_days`) |
| 1 | The **tests** of a build (the build record stays, marked "tests removed") | `tests_days` | 90 days |
| 2 | The **build record** with any tests it still has | `builds_days` | 180 days (not below `tests_days`) |

Each level only runs when the database is still at or above the trigger after the one before. Opening an old test whose steps were removed shows "Steps removed to save space" instead of the steps; the result, error and history are still there.

**Never deleted, at any step:**
- a [kept build](#keep-a-build) and its tests
- the newest N builds of every lane (default 5), even in an emergency
- steps and tests newer than 7 days and build records newer than 30 days, whatever the settings say
- anything outside builds and tests: users, settings, triage, assignments, quarantine and audit records

The ages accept whole days: steps 7 to 90, tests 7 to 730 (steps not above tests), build records 30 to 3650 (not below tests).

### Settings

| Setting | Meaning | Default |
|---|---|---|
| **Quota** (`db_storage_limit_mb`) | The size limit, as **data size** in MB (see below). Empty: retention does nothing. | empty |
| **Trigger** (`trigger_pct`) | A run deletes only while usage is at or above this share of the quota. 50 to 99, so a typo cannot start deleting at once. | 90% |
| **Emergency** (`emergency_pct`) | If usage is still at or above this after all three levels, the ages step down (below). 90 to 100, above the trigger. | 97% |
| **Steps age**, **Tests age**, **Builds age** | The three ages above. | 30 / 90 / 180 days |
| **Keep newest per lane** | The newest N builds of each lane are never deleted. | 5 |
| **Speed** | `gentle`, `normal` or `fast` (below). | gentle |
| **Start**, **Time zone**, **Max run** | When the nightly run may start and how long it may last, in an IANA time zone such as `America/Toronto`. It follows daylight saving: 01:00 is 06:00 UTC in winter and 05:00 UTC in summer. | 01:00, UTC, 60 minutes |

**Why data size and not file size.** The size is measured from the sum of the document sizes plus the indexes, because deleting documents often leaves the database *file* the same size while the space is reused later. A job watching the file would never see progress. The page shows both numbers and the ratio between them (measured once, when you first set the quota). On a database where the file is 1.09 times the data, a 200 GB disk fits about 183 GB of data, so the page suggests about 174 GB with a margin.

### Warnings on the page

The page lists lanes where the cleanup can leave a feature with less history than it needs. Today that is **quarantine rules**. A rule looks at the last N builds of a lane (10 unless you set it) and, if you set `max_window_days`, at no more than that many days. Retention deletes the tests of builds older than the tests age, but always keeps the newest builds of every lane (default 5) with their tests.

**Example.** A lane runs once a month and its quarantine rules look at the last 10 builds. Only 3 builds are newer than 90 days, and the newest 5 always stay, so the rules see 5 builds of results, not 10, and may quarantine a test too early. The page says so. To fix it, raise **Keep newest per lane** to 10 or more, or raise the tests age. A lane that runs every day has hundreds of builds inside 90 days and is not listed. A rule with `max_window_days` above the tests age is listed too.

### Speed

| Speed | Tests per batch (up to) | Pause between batches | Daily cap |
|---|---|---|---|
| gentle | 500 | 2 s, or 3 × the last batch | 5% of the quota |
| normal | 1,000 | 1 s, or 2 × the last batch | 10% |
| fast | 2,000 | 0.5 s, or 1 × the last batch | 25% |

The batch starts small and grows while the database answers quickly, and shrinks when it is slow, so a busy database slows the job down by itself. A run stops at the daily cap, at the end of its time window, or when usage is under the trigger. A big backlog therefore drains over several nights: with a 200 GB quota and 100 GB to delete, `gentle` frees about 10 GB a night.

### Emergency steps

If usage is still at or above the emergency level after both levels at the configured ages, **and nothing at those ages is left to delete**, retention lowers the age step by step at speed `fast`, without the daily cap or the time window: steps 14, 7 days, then tests 60, 30, 14, 7 days, then build records 90, 60, 30 days (only the steps below your settings). It re-checks after every step and stops as soon as usage is under the trigger. The end of the list, 7 days for steps and tests and 30 days for build records, is the last resort and cannot be changed. While old data is still waiting at the configured ages, the gentle nightly runs do the work, however full the database is. Every step is written to the audit log and the admins get an email (at most one per kind per day).

### Dry run first

Until an admin confirms, every run is a **dry run**: it counts and deletes nothing. **Preview** starts one on demand and shows what a run would delete (builds, tests, size, usage after each level, whether emergency steps would be needed, kept and protected builds skipped, and how many nights it would take at the chosen speed). After at least one finished dry run, **Confirm** switches to real runs. **Pause** stops a running run before its next batch.

### Checks while it runs

After the first 200 tests it deletes or strips, retention checks that the data size really fell. If it did not, the measure cannot be trusted on this database: the run stops (`self_check_failed`) and the admins are told. A worker that dies mid-run does not lose the work: another worker takes the run over and continues. Only one run goes at a time, whichever worker starts it.

### Runs

Each run is a record you can see in the list on the page (and through `GET /api/build/purge/jobs?source=retention`): when it ran, what it deleted, usage before and after, and why it stopped: under the trigger, daily cap, window ended, paused, cancelled, nothing left to delete, self-check failed, or an error. Run records are kept 90 days.

### Keep a build

Keep a build (the pin on the build in Launches) to protect it: it and its tests are never deleted by retention or a [purge](#how-a-purge-runs), however old it is or full the database gets. Operators and admins can keep and release a build, with a note ("2026.12 release candidate"). A purge that includes a kept build is refused, and the purge estimate leaves kept builds out and counts them. A kept build still appears in lane history like any other.

- **Keep several at once.** Select rows in the builds table (Launches, Table view) and use **Keep selected** or **Release selected**. A kept build shows a pin; hover it to see who kept it and the note.
- **Find the kept builds.** In the builds table, the pin button in the last column header (**Show only kept builds**) limits the table to kept builds over all pages, with the right count. Click it again to see every build. Admins can also read a build's `keep` field through the API and the MCP tools (`kept` on `list_builds` and `get_build_detail`).
- **Deleting a kept build is refused.** The delete button and a purge answer that the build is kept and must be released first.

### A build whose steps or tests were removed

**Steps removed (Level 0).** The build and all its tests stay in Launches, with their results, durations and error messages. Opening a test shows "Steps removed to save space" instead of the step list, with the date retention removed them. This works in every view, including several lanes at once and history. The build carries a "steps removed" tag. The MCP tools answer the same way: `get_test_detail` with `include_steps` returns no steps and a note, and `get_build_detail` shows `steps_removed_at`.

**Tests removed (Level 1).** It stays in Launches with its totals and a label saying when the tests were removed by retention, and its test list is empty. Rules that look back over past builds (quarantine windows, flaky detection, new failures) can only look as far back as the tests that are kept.

---

## Audit Log and Plugins

- **Audit Log** (licence feature) lists system events with timestamp, user, entity type, action, resource and IP. Filter by username, entity type and date range. Retention is set under [Security Settings](#security-settings).
- **Plugin Center** installs and updates the Auto-Triage, Auto-Heal, Notifications and SSO plugins. See [Installation](./installation.md#how-do-i-install-plugins).

---

Next: [Troubleshooting →](./troubleshooting.md)
