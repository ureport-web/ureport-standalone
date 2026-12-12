---
sidebar_position: 3
title: Glossary
description: Plain-language definitions of the terms UReport uses — lane, build, launch, triage, quarantine, assignment, auto-heal, signal, playbook and more — with a short example and a link to the full page for each.
---

# Glossary

UReport uses a handful of words in a specific way. This page explains each one in a few lines, with an example, and links to the page that covers it fully. The examples all use one made-up team: they test a service called `checkout-service` with a nightly suite called `nightly-regression`.

Not sure where to start? Read [Life of a Failing Test](./failure-lifecycle.md) first. It follows one failing test through most of the terms below.

- [Results](#results): what you send to UReport and how it is grouped
- [Looking at failures](#looking-at-failures): what you do with a failing test
- [Automation](#automation): what UReport does for you
- [Numbers and sharing](#numbers-and-sharing)
- [Administration](#administration)

---

## Results

### Product lane

**What it is.** One stream of builds that you want to compare run after run. A lane is a product plus a type, and optionally more fields such as environment, browser or team.

**Why it exists.** Results from different suites, browsers or environments should not be mixed. A lane keeps the history of one suite together, so "is it getting worse?" has a clear answer.

**Example.** `checkout-service` + `nightly-regression` + `Staging` + `Chrome` is one lane. The same suite on `Firefox` is another lane.

You never create a lane by hand. It appears when the first build for it is reported. See [Product Lanes](./getting-started.md#product-lanes).

### Product and type

The two required fields of every lane. **Product** is the application or system under test (`checkout-service`). **Type** is the kind of testing (`nightly-regression`, `API`, `UI`). See [Product Lane fields](./getting-started.md#product-lane-fields).

### Build

**What it is.** One run of one lane. A build has a number (often your CI run number), start and end times, and the totals of its tests.

**Example.** Build `512` of `checkout-service` / `nightly-regression` ran 400 tests overnight: 392 passed, 6 failed, 2 were skipped.

Your reporter creates the build, sends the tests, and then finalizes the build, which totals the results and starts quarantine, notifications, auto-triage and auto-heal. See [How a test result gets into UReport](./getting-started.md#how-a-test-result-gets-into-ureport).

### Test and UID

A **test** is one result inside a build. Its **UID** is the identifier that stays the same from build to build, so UReport can tell that "pay with saved card" in build 512 is the same test as in build 511. Most history features (quarantine, assignment, triage matching, flaky detection) depend on a stable UID.

### Test status

Every test result has a status: `PASS`, `FAIL`, `SKIP`, `WARNING`, or a rerun status (`RERUN_PASS` when a test passed on retry). See [Test Statuses](./getting-started.md#test-statuses).

### Launch and Launches

**Launches** is the main workspace page. A **launch** is a build opened in it: the tests of the build, with filters, views, triage and bulk actions. See [Test Analysis](./test-analysis.md).

### Cycle

**What it is.** One run across several lanes, for example one night. The API and the [MCP server](./ai-analysis.md#mcp-server) group builds into cycles so a tool can say "the latest night" and compare it with the one before.

**Example.** A preset has 4 lanes. The night of Monday produced 4 builds, one per lane. Together they are one cycle. If only 1 of 4 lanes ran, the cycle is incomplete and can be skipped.

### Preset

**What it is.** A saved set of lanes you want to look at together.

**Example.** A preset called `Checkout nightly` holds the UI lane and the API lane of `checkout-service`. Select it once and both open. MCP tools take a preset name to know which lanes to read. See [Presets](./administration.md#presets).

### Relation

**What it is.** Extra information attached to a test, such as its **component**, **team**, **tag**, or any custom field your reporter sends.

**Why it exists.** It lets you filter and group by who owns a test or what it covers, not only by its name.

**Example.** `pay with saved card` carries component `Payments`, team `Checkout` and tag `smoke`. You can then filter Launches to "team Checkout" and group the Summary view by component. See [Test Relations](./test-analysis.md#test-relations).

---

## Looking at failures

### Triage (investigation)

**What it is.** A recorded decision about why a test failed: a **cause** (for example Defect or Automation Issue) plus a **tracking number**, usually a ticket.

**Why it exists.** So the team does not investigate the same failure twice, and so the question "who is on it?" has an answer that lasts.

**Example.** A login test fails with a timeout. Sam triages it as Defect with ticket `SHOP-123`. The test now shows as triaged, and the same failure on tests with the same error can carry the same cause. A manual triage does not expire. See [Triage](./test-analysis.md#triage).

### Outage

**What it is.** A broader incident, such as a broken environment or a failing dependency, that makes many tests fail at once. Linking a test to an outage says "this is not the test's fault".

**Example.** The payment sandbox is down for an hour and 40 tests fail. Link them to one outage instead of triaging 40 defects. See [Link as Outage](./test-analysis.md#link-as-outage).

### Custom state

An admin-defined label for a failure that is a status, not a cause, such as "Blocked by dependency" or "Won't fix". Each state has a lifetime in days, after which it stops applying. See [Custom States](./test-analysis.md#custom-states).

### Assignment

**What it is.** Giving a failing test to a person, who gets an email. The assignment stays open until it is resolved or closed, and the assigner can send follow-up reminders.

**Why it exists.** Triage says *what* a failure is. Assignment says *who* is looking at it.

**Example.** Priya assigns `checkout > pay with saved card` to Sam. Sam gets an email. When Sam triages it, the assignment closes. See [Assignment](./assignment.md) and [what closes an assignment](./failure-lifecycle.md#what-closes-an-assignment).

### Flaky test

A test that fails and passes without a code change. UReport finds them from the results history. [Insights](./insights.md) lists the flaky tests that nobody has handled yet. See also [behavior analysis](./test-analysis.md).

---

## Automation

### Quarantine

**What it is.** A rule-based way to take a test that keeps failing out of the way. While a test is quarantined it is hidden from the Launches list by default and left out of the totals and pass rate shown there. It still runs, and its results are kept.

**Why it exists.** One flaky test should not turn a whole night red and bury the real failures.

**Example.** The rule "total failures ≥ 3 in the build window" quarantines `pay with saved card` after its third failure. After it passes enough builds in a row it is released again. A person can also **resolve** it or **exempt** it by hand. See [Quarantine](./quarantine.md) and [Resolve vs Exempt](./quarantine.md#resolve-vs-exempt).

### Auto-triage

**What it is.** A plugin that copies an earlier triage to a new failing test with the same failure (the same token, error message or stack trace), so nobody has to repeat the work.

**Example.** Monday: Sam triages a failure as Defect `SHOP-123`. Tuesday: another test fails with the same error. Auto-triage labels it with the same cause and ticket. Only a person's triage is ever copied, and no copy lasts for ever: it stops applying after its review period, and never past the lane's Source age limit. See [Auto-Triage](./auto-triage.md).

### Auto-heal

**What it is.** A plugin that sends a failing test to an [agent](#agent). The agent proposes a fix with an AI, runs the test to check the fix, and opens a pull request.

**Example.** A selector change breaks tests overnight. In the morning there is a pull request with the proposed fix, waiting for review. See [Auto-Heal](./auto-heal.md).

### Signal

**What it is.** The record of one auto-heal run for one failing test. It moves through statuses such as `pending`, `running`, `pr_created` and `completed`.

**Example.** The signal for `pay with saved card` is `pr_created`: a fix was applied, the test passed, and a pull request exists. See [Signal Statuses](./auto-heal.md#signal-statuses).

### Playbook

**What it is.** The recipe an agent follows for a heal job: check out the code, install, ask the AI to fix the failing test, run it, open a pull request. You write it once and a lane points at it.

**Example.** A playbook `Playwright + GitHub` checks out `checkout-service`, asks the AI to fix the failing spec, runs `npx playwright test {test.file}`, and opens a pull request. See [Playbooks](./auto-heal.md#playbooks).

### Exclusion rule

A rule that keeps a test from ever opening an auto-heal signal, for tests the agent cannot fix, such as a known infrastructure error. See [Exclusion Rules](./auto-heal.md#exclusion-rules).

### Agent

**What it is.** A small program (`ureport-agent`) that runs on a machine of yours and does the work for auto-heal and for reruns, using your code and your tools.

There are two kinds. A **personal agent** belongs to one person and handles their reruns and the heals they start by hand. A **global agent** is shared and handles automatic heal signals. See [ureport-agent](./ureport-agent.md).

### Rerun

Running a failing test again from UReport, through your personal agent, to see whether it passes. See [ureport-agent](./ureport-agent.md).

### Notification rule

A rule that emails people when a finished build has tests that match its conditions: statuses, a name pattern, and relations such as a team or tag. Example: email the checkout team when a `nightly-regression` build has failing tests tagged `smoke`. Needs the notifications licence. **Test rule** in the rule editor shows which past builds a rule would have emailed for, without sending anything. See [Notifications](./notifications.md).

---

## Numbers and sharing

### Data retention

**What it is.** A licensed plugin that keeps the database under a size limit by taking the steps out of old tests first (the test rows stay), then deleting old tests, and later old build records, slowly and oldest first. It never touches anything but builds and tests, and never changes kept builds, the newest builds of each lane, or anything from the last 7 days (steps and tests) or 30 days (build records).

**Example.** The limit is 200 GB and the database is at 190 GB. Each night at 01:00 retention removes the steps of tests in builds older than 30 days, a few GB at a time, until the database is under 90%; only if that is not enough does it delete tests of builds older than 90 days. The test rows and build records stay with their totals. See [Data Retention](./administration.md#data-retention).

### Steps removed

**What it is.** The step-by-step detail (setup, body, teardown) of a test that [data retention](#data-retention) took out to save space. The test itself stays, with its result, duration, error message and history; its build is marked "steps removed".

**Example.** You open a failed test from last quarter. It still shows the error and the history, and where the steps were it says "Steps removed to save space". A build you pinned as a [kept build](#kept-build) keeps its steps.

### Kept build

A build an operator or admin pinned (with a note such as "2026.12 release candidate"). A kept build and its tests are never deleted by [data retention](#data-retention) or a purge. See [Keep a build](./administration.md#keep-a-build).

### Insights

A page of numbers about how your team handles failures over a period: quarantine, triage, assignment, test speed, flaky tests, auto-heal and how accurate the AI analysis is. See [Insights](./insights.md).

### Dashboard and widget

A **dashboard** is a page you build from **widgets**: pass-rate charts, pie charts, heatmaps, top failing tests and more. Dashboards can be shared. See [Dashboards](./dashboards.md).

### AI analysis

A button on a failing test (**Analyze with AI**) that asks an AI provider for the likely cause and a suggested fix. See [AI Analysis](./ai-analysis.md).

### MCP server

A read-only connection that lets an AI assistant answer questions from your UReport data, such as "what failed in `nightly-regression` last night that did not fail the night before?". It cannot change anything. See [MCP Server](./ai-analysis.md#mcp-server).

---

## Administration

### Role

What a user may do: **admin** (everything, including Settings, Users and deleting data), **operator** (create and update builds, tests, assignments, investigations and relations, and their own dashboards; no Settings or Users) or **viewer** (read only). See [User Management](./administration.md#user-management).

### API token

A secret tied to one account that reporters and scripts use to talk to UReport. Create it under **Account → API token**. The account needs the operator or admin role to send results. See [Before you start](./getting-started.md#before-you-start-get-an-api-token).

### Seat and licence

A **seat** is one active user. Without a licence key the instance runs on the Community plan with 5 seats. Some features, such as notifications, dashboard sharing and the audit log, need a licence feature. See [License](./administration.md#license).
