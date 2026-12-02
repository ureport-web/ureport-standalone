---
sidebar_position: 6
title: Notifications
description: Set up email alerts in UReport triggered by build results. Configure rules by status, test name pattern and relation filters to notify your team when tests fail.
---

# Notifications

UReport can automatically email your team when a build finishes and its test results match conditions you define — no manual checking required.

**The problem it solves:** nobody watches the Launches page all night. A rule such as "email the checkout team when any test tagged `smoke` fails in `nightly-regression`" puts the failure in the right inbox minutes after the run ends.

:::info[Licence]
Build notification rules need the `notifications` licence feature (shown as **Pro** in the UI). Without it the bell icon on Launches is disabled and the email settings in **Settings** are locked. Notifications are delivered by the `notifications` plugin.
:::

---

## How Notifications Work

When a build's status is calculated (`POST /api/build/status/calculate/{buildId}` — the call your reporter makes at the end of a run, see [Getting Started](./getting-started.md#step-3--finalize-build-status)), UReport evaluates all enabled notification rules for that product lane. If any rule's conditions are met by the build's test results, an email is sent to the configured recipients.

:::info
Tests with an **active** [Quarantine](./quarantine.md) record in the same product and type are left out of rule evaluation, so known-flaky tests do not trigger false alarms. Resolved and exempt tests are not left out.
:::

Each recipient gets **one email per build run**, even when several of their rules match. It lists every rule that matched, and the matching tests once each.

**The email contains:**

- The name of the rule(s) that triggered. The subject is `UReport: <product> / <type> — build complete — rule "<name>" triggered`, or `N rules triggered` when several matched.
- Build metadata — product, type, build, and (when set) team, version, browser, device, platform, platform version, stage and any extras
- Test result summary — total, pass, fail, skip counts of the build (see [Result counts](#result-counts-in-the-email))
- The tests that triggered the rule(s) with their status — the first 50 per rule when more match
- A **View Results** link that opens the build in the [Launches](./test-analysis.md) page (only when **Frontend URL** is set, see [Email Setup](#email-setup))

Test names, rule names and build fields are shown as plain text, so names containing characters such as `<Button>` appear as written.

---

## Managing Rules

Rules are managed per product lane. There are two ways in:

- On the **Launches** page, click the **bell icon** in the toolbar (tooltip **Notification Rules**) to open the Notification Rules panel for the current product/type.
- In **Settings → Product lanes**, edit the lane and use the **Notification** section (a new lane must be saved first).

In the panel you can add, edit, enable/disable, or delete rules. Only **admins** can change rules; other roles see the list read-only.

### Rule Fields

| Field | Required | Description |
|---|---|---|
| **Rule Name** | Yes | Label shown in the UI and in the email |
| **Recipients** | Yes | One or more UReport users to email (type to search). Users need an email address on their account. |
| **Product Lane Scope** | No | Narrow to specific builds by: version, team, browser, device, platform, platform version, stage and custom parameters (extras). Leave blank to match every lane of the product/type. |
| **Statuses** | No | Which test result statuses to look for — FAIL, SKIP, or PASS. Defaults to FAIL. |
| **Name / UID Pattern (regex)** | No | Case-insensitive regex matched against the test name **or** UID. Only matching tests are considered. An invalid regex is rejected when you save. |
| **Relation Conditions** | No | Filter by test relation attributes — tags, teams, components, or custom fields. |
| **Logic** | No | AND or OR — controls how multiple **relation conditions** combine. Has no effect on statuses or name pattern. |
| **Enabled** | — | Toggle a rule on/off without deleting it. Only enabled rules send email. |

:::info
Recipients must be existing UReport users with an email address on their profile. Users without an email address are silently skipped.
:::

### Example

| Rule | Settings | What it does |
|---|---|---|
| `Checkout smoke failures` | Scope: stage = `staging`; Statuses: FAIL; Relation: tags = `smoke`; Recipients: the checkout-service owners | Emails them when a `smoke` test fails on staging builds of the lane |
| `Payment skips` | Statuses: SKIP; Name pattern: `^payment/` | Emails the payments channel owner when tests under `payment/` are skipped |

### Test a rule before you rely on it

**What it is.** The **Test rule** button in the rule editor shows which of the lane's latest finished builds the rule would have emailed for. Nothing is sent.

**Why it exists.** A rule that is too narrow stays silent, and you only find out when a failure goes unnoticed. A rule that is too broad fills inboxes. The button answers "does this do what I meant?" on real builds before the next night's run.

**Example.** You write `Checkout smoke failures` (scope: stage = `staging`, relation: tags = `smoke`) and click **Test rule**. The result says `2 of 10 latest builds would have sent an email`. Build 512 lists 3 matching tests. Build 511 says `No test has the relation conditions`, so you know 511 had no `smoke` test at all. Each line also shows the build's variant, such as `(stage: staging)`. Builds of other variants, for example `production`, are not listed: the panel only says how many newer ones were left out.

How to read it:

| Line | Meaning |
|---|---|
| **N of M latest builds would have sent an email** | M is the number of finished builds checked (the latest 10 that the rule's scope covers). |
| **Build, date, N test(s)** | The rule would have fired. The first matching tests are listed. `50+` means more than 50 match. |
| **N newer build(s) of other variants were left out** | The lane has builds the rule's Product Lane Scope does not cover (other browser, stage, team ...). They are not counted. A rule with a blank scope covers every variant, so the latest 10 builds of any variant are listed. |
| **No test has the relation conditions** | No test of the lane carries the relation conditions of the rule. |
| **N test(s) with the chosen statuses, M of them quarantined, none match the rule** | The build has failing tests, but the name pattern (or relation conditions) excludes them, or they are quarantined now. |
| **No test with the chosen statuses** | The build had no test with the statuses of the rule. |
| **No email address, so no mail** | A recipient has no email address on their account. They are skipped. |
| **recipient(s) no longer exist** | A recipient was deleted from UReport. |

The test uses the same matching as a real send: scope, statuses, name pattern, relation conditions, and the lane's quarantined tests left out. Things can differ from what happened on the night: a real send only looks at tests stored since the build's previous status calculation, while the test looks at all tests of the build; quarantine is read as it is now; and the email settings are not checked (see [Email Setup](#email-setup)). It works on an unsaved rule, so try it before you click **Save**. Only admins can use it.

The same check is available as `POST /api/setting/notification/dry-run` in the interactive Swagger docs (**Help → API Doc**).

---

## How Conditions Work

A rule fires when, after the status calculation, at least one test simultaneously satisfies **all** of:

1. The build matches the rule's **scope** (or scope is empty)
2. The test's status is one of the rule's **statuses**
3. The test's name or UID matches the **name pattern** (if set)
4. The test's relation satisfies the **relation conditions** (if set)
5. The test is not actively quarantined

### AND vs OR Logic

Logic controls how **multiple relation conditions** combine only. It has no effect on statuses or name pattern.

| Logic | Behaviour | Example |
|---|---|---|
| **AND** | A test must satisfy every relation condition | tags = "smoke" AND teams = "checkout-team" |
| **OR** | A test must satisfy at least one relation condition | tags = "smoke" OR tags = "regression" |

### Relation Conditions

Relation conditions filter by attributes stored in [Test Relations](./test-analysis.md#test-relations) — tags, teams, components, and any custom fields defined for the product lane. Each condition has a **type** (e.g. Tags) and one or more **values** (e.g. "smoke", "regression"). A test satisfies the condition if its relation has any of the selected values for that type. Values are compared exactly (case-sensitive).

:::info
Relation condition options are populated from existing Test Relations for the product lane. If the dropdowns are empty, check that Test Relations exist for the lane.
:::

---

## Multi-Run Builds and Notification Behaviour

When multiple CI pipeline runs share the same **product / type / build number**, UReport merges them into a single build document. Rule evaluation is scoped to the tests stored since the previous status calculation of that build, so a second run does not re-alert on tests of the first run.

### Result counts in the email

The **Total / Pass / Fail / Skip** numbers in the email are the build's counts at the moment the status was calculated: the last status of every test uid stored in the build, so they include earlier runs of the same build. The **list of triggered tests** is limited to the current run.

:::note[Counts cover the whole build]
The email footer reads "These counts cover the whole build of this product lane, including every pipeline run that shares this build number". Only the list of triggered tests below the counts is limited to the current run.
:::

### Known limitation — raw API / incremental uploads

The per-run scoping uses the time of the previous status calculation (`prev_end_time`) as the boundary. This works correctly when all tests are uploaded **before** the status calculation call, which is the standard reporter flow.

If you use the raw API and upload tests while another run is still in progress, tests stored before the boundary may fall outside the window and not be evaluated for that run's notification. A notification for those tests may be missed or delayed to a later run.

**Workaround:** upload all tests for a run before calling the status calculation endpoint, or use the official UReport reporter, which does this automatically.

---

## Email Setup

Notifications require SMTP to be configured. Go to **Settings → System Settings → Integrations** and use the **Email Notification** card.

| Setting | Description |
|---|---|
| **Email Provider** | **Gmail**, **Outlook / Office 365**, or **Custom SMTP**. Gmail (`smtp.gmail.com`, 465, TLS) and Outlook (`smtp.office365.com`, 587) fill in server, port and encryption for you. |
| **SMTP Host / Port / Secure** | Custom SMTP only: your mail server, its port, and whether to use TLS from the start (usually port 465). |
| **Sender Address** | The address used to send notification emails |
| **Password / App Password** | The account's password. For Gmail this must be an app password — not your account password. Generate one in Google Account → Security → 2-Step Verification → App Passwords. Required for Gmail and Outlook; optional for Custom SMTP. A saved password is not shown; click **Change** to replace it. |
| **Frontend URL** | The base URL of the UReport web app, used for the "View Results" link. Include the `/nextgen` path if your instance serves the UI there, e.g. `https://ureport.example.com/nextgen`. Without it the email has no link. |

:::warning
For Gmail, using your main Google account password will not work. You must use a Gmail App Password generated specifically for UReport.
:::

Changes to the sender, password, host, port or encryption take effect on the next email — no server restart is needed. The same settings are used for registration confirmation, password reset and assignment emails.

If email is not configured, rules are still evaluated but no emails are sent. The server logs: `[notifications] Email not configured, skipping build notification email` (or `Email password not configured` when the password is missing for Gmail or Outlook).

:::tip[Test it]
Click **Test rule** in the rule editor first: it checks the rule on past builds without sending anything. To also check email delivery, create a rule with a blank scope, statuses FAIL and yourself as the only recipient, then run a new build of that lane that contains a failing test. If no email arrives, check the server log for the two messages above. Re-calculating the status of an old build will not work as a test: only tests stored since the previous calculation are evaluated.
:::

---

## User Registration Emails

When SMTP is configured, UReport also sends (see [Administration](./administration.md#self-registration)):

- **Email confirmation** — new users receive a confirmation link (valid 24 hours) after sign-up; clicking it activates their account without admin approval
- **Password reset** — users can request a reset link (valid 1 hour) from the login page. Accounts that sign in through SSO are told to reset their password at their identity provider.

Without SMTP, new accounts stay `pending` until an admin manually approves them in **Settings → Users**.

---

Next: [Quarantine →](./quarantine.md)
