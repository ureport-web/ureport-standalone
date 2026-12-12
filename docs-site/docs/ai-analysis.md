---
sidebar_position: 9
title: AI Analysis
description: LLM-powered root cause analysis for failed tests in UReport. Supports AWS Bedrock, Anthropic Claude, OpenAI, Gemini, and Ollama. Includes MCP server for AI assistant integration.
---

# AI Root Cause Analysis

Instantly understand why any test failed — root cause category, confidence score, plain-English explanation, and a suggested fix, powered by the LLM provider of your choice.

**What problem it solves.** After a nightly run, 80 tests are red and many fail for the same few reasons. Reading each stack trace is slow. AI analysis reads the error, stack and recent history for you, and groups identical failures so a single click covers all of them. For example, 40 tests fail with `connect ECONNREFUSED 10.0.0.5:5432`: one analysis says *Environment Issue* (database unreachable), the 39 siblings get the same answer, and you go straight to the infrastructure team instead of opening 40 tests.

AI analysis is part of the `auto-triage` licence feature (see [Auto-Triage](./auto-triage.md)). It complements, and does not replace, a person's [triage](./test-analysis.md#triage): the AI category is a suggestion, and what people record is what [Insights](./insights.md#ai-accuracy) compares it with.

---

## How It Works

When a test fails, click **Analyze with AI** in the AI row of the test detail panel (**Copy prompt** next to it copies the same prompt so you can paste it into any AI chat). UReport sends the test name and file, the error message, the first 30 lines of the stack trace, step context, the last 5 runs of the same test and up to 3 causes people recorded for it before to your configured LLM. The model returns:

| Output | Description |
|---|---|
| **Root Cause Category** | One of six categories — see [Root Cause Categories](#root-cause-categories) below |
| **Confidence Score** | 0–100% confidence in the category, shown as a bar. Low scores indicate ambiguous failures worth reviewing manually. |
| **Explanation** | Plain-English description of what failed (the assertion, selector, API call or step) and why, based on the error and execution context |
| **Suggested Fix** | Actionable recommendation — a config change, code fix, or environment check |
| **Flakiness Signal** | One of four values: `consistent`, `intermittent`, `regression`, or `new`. Signals the failure pattern observed across runs — useful for distinguishing a brand-new failure from a recurring flaky test. |
| **Related Patterns** | String array of patterns identified across similar failures in the same suite — surfaces common error themes so you can address systemic issues |

:::info[Who sees the button]
The button appears in the AI row of the test detail panel (use it on failed tests; the analysis reads the failure), and only for **admin** and **operator** users on a licence with the `auto-triage` feature, once an AI provider is configured. Viewers do not see it. After an analysis the panel shows a **cached** label when the result was reused, an "Applied to N other test(s)" badge, and a re-analyze button.
:::

### Caching

Results are cached by **error fingerprint** (a SHA-1 hash of the error message and stack trace). The cache is not limited to one build: if ten tests, in this build or a later one, share the same failure, only the first triggers an LLM call — the rest receive the cached result instantly at no extra cost.

### Sibling Deduplication

When a test is analyzed, UReport checks all other tests (with a different uid) in the same build that share the exact same error message *and* stack trace. Those siblings are immediately marked as analyzed with the same result, without triggering additional LLM calls. Clicking "Analyze with AI" on one test can resolve dozens of identical failures at once.

### Step Context Window

When a failing test has steps, the LLM receives a window of steps (setup, body and teardown combined) centred on the **last failed step**: the **5 steps immediately before** it and the **3 steps immediately after**, each with its status and the first 200 characters of its detail. This gives the model both the lead-up and any cleanup/teardown context without bloating the prompt with the entire test run.

:::tip
Submitting steps via your reporter significantly improves analysis quality. Without steps, the model only sees the error message and stack trace.
:::

### Human Feedback Loop

There are no Confirm or Override buttons. Feedback is collected from what you already do: when you [triage](./test-analysis.md#triage) a test that has an AI analysis and choose an issue type, UReport stores that issue type next to the AI result as the human cause. Triaging with a different cause than the AI suggested is the "override".

Over time, this lets you see how accurate the AI is for your specific test suite. The [AI accuracy Insights](./insights.md#ai-accuracy) area shows the AI category against the human cause as a grid. The human cause is free text, so UReport deliberately shows no single accuracy percentage.

:::tip[Keep issue types consistent]
Use the same issue type names (Settings → Issue types, see [Administration](./administration.md#issue-types)) when triaging. "Environment Issue" and "env flake" count as different causes in the AI accuracy grid.
:::

---

## Setup

1. Go to **Settings → Integrations → AI Integration**
2. Choose an **AI Provider**:

| Provider (as listed) | What you enter | Default model | Notes |
|---|---|---|---|
| **AWS Bedrock (Claude)** | AWS Region (default `us-east-1`) and an optional AWS Role ARN | `us.anthropic.claude-sonnet-4-5-20250929-v1:0` | Recommended for enterprise — stays within your AWS boundary. If a Role ARN is set, UReport assumes it via STS before calling Bedrock. There is no access key field; the server uses its own AWS credentials. |
| **Claude (Anthropic)** | API Key | `claude-haiku-4-5-20251001` | Direct API; good if your team already uses Claude |
| **OpenAI** | API Key, optional Base URL | `gpt-4o-mini` | The Base URL lets you point at an OpenAI-compatible endpoint |
| **Gemini (Google)** | API Key | `gemini-2.0-flash` | |
| **Ollama (Local)** | Base URL (for example `http://localhost:11434`) | `llama3.2` | For local or air-gapped deployments, no key needed |

3. Optionally type a **Model** to override the default, then click **Test connection**. It sends a small "PONG" request and shows "Connected via" followed by the provider name on success.
4. Click **Save**. Takes effect immediately — no server restart required. Saved API keys are shown as "Configured" with a **Change** button and are never displayed again.

:::info
Only admins can open Settings and configure the AI provider. The **Analyze with AI** button is shown to admin and operator users only (and needs the `auto-triage` licence feature), once a provider is configured.
:::

---

## Using AI Analysis

1. Click any failing test in the Launches view to open the detail panel
2. Click **Analyze with AI** — analysis usually takes a few seconds, depending on your provider
3. Review: root cause category badge, flakiness signal badge, confidence bar, what failed, why it failed, suggested fix
4. When you triage the test, pick the cause you believe is right: that is what feeds the accuracy tracking

---

## MCP Server

UReport ships a built-in [Model Context Protocol (MCP)](https://modelcontextprotocol.io) server at `POST /mcp`. Connect any MCP-compatible AI assistant and query your builds, test results, and pass rate trends in plain language — no browser required. It exposes 26 read-only tools. The MCP server is not tied to the AI provider configured above: that provider is only used by **Analyze with AI**. The assistant you connect uses its own model.

**What problem it solves.** The people who ask "what failed last night, and does anyone own it?" are often in a chat or an IDE, not in UReport. With MCP they ask the question where they are. For example: "Which of last night's new failures are not quarantined, assigned or investigated yet, and which already have an [auto-heal](./auto-heal.md) PR?"


**MCP is not Claude-only.** Any compatible client works: Claude Desktop, Claude Code, Cursor, Windsurf, Cline, Continue.dev, and others.

### Connect an MCP Client

**Step 1 — Get your API token:** Open **Account** in the sidebar (or click your avatar) → **API token** tab → **Generate token**. The token acts as you, so the MCP sees the same data you do.

**Step 2 — Add UReport to your MCP config** (e.g. `.mcp.json` for Claude Code, `mcp.json` in Cursor):

```json
{
  "mcpServers": {
    "ureport": {
      "type": "http",
      "url": "http://your-ureport-host:4100/mcp",
      "headers": {
        "Authorization": "Bearer YOUR_API_TOKEN"
      }
    }
  }
}
```

Replace `http://your-ureport-host:4100` with your actual backend URL (local dev: `http://localhost:4100`).

**Step 3 — Restart your AI client.** UReport tools will appear in the available tool list. The endpoint is stateless and accepts the token as `Authorization: Bearer <token>` (a signed-in session also works). An invalid token returns 401.

### Available MCP Tools

| Tool | Description |
|---|---|
| `list_presets` | List all saved [presets](./administration.md#presets) with their lane filters (product, type, version, browser, platform, platform version, team, stage, device, extras), so you can check what a preset covers. Call this first — preset names are required by `list_builds`, `get_statistics` and `get_new_failures`. |
| `list_products` | Products and build types that reported builds recently (`since_days` default 90, `search` by name, `limit` up to 200), with build count, last run and the teams, stages and platforms seen. Use it to find valid `product` / `type` values when you have no preset. |
| `list_builds` | List recent builds matching a saved preset, grouped by build cycle (`cycles` 1–10, default 3). Accepts a time window (`since_hours`, `since`, `before`). Each lane also has `kept`, `tests_removed_at` and `steps_removed_at` (see `get_build_detail`). |
| `search_builds` | List recent builds using explicit filters: product, type, version, browser, device, platform, team, stage (`limit` 1–50, default 10). Accepts a time window. Each build also has `kept`, `tests_removed_at` and `steps_removed_at`. |
| `get_statistics` | Pass/fail counts and pass rate for builds matching a saved preset (or several presets merged). Every lane, cycle and period has `pass_rate` and `pass_rate_excl_quarantine`, with the `quarantined_*` counts. Accepts a time window, or `from` / `to` dates (Toronto time, no cycle cap) rolled up per day or Sunday–Saturday week with `group_by`. See [Pass rate and quarantine](#pass-rate-and-quarantine). Each lane has `previous_pass_rate` and `pass_rate_delta` (points) against the same lane in the next older cycle, and so does the combined line. |
| `search_statistics` | Pass/fail stats using explicit filters (same shape as `search_builds`), with `pass_rate_excl_quarantine` and the `quarantined_*` counts. Accepts a time window or `from` / `to` dates. |
| `get_failure_summary` | What failed in a time window (default last 24 hours) on a lane, grouped by error message, component, team, tag, file, lane, a custom relation field or a Settings group filter such as "Owner" (`group_by: group_filter` with `group_filter`; add `group` to keep one group). Each test says whether it is still failing in its newest run, the first build it failed in (`first_failed_build`) and its `groups`. Error messages are cut (300 characters per test, 200 for the group key); `max_message_chars` keeps more and `compact: true` drops file, tags, components and custom fields. Each test has `test_url` (the test in the launch of its latest failing run). `failing_since_window_start: true` means it already failed in the oldest build of the window (`oldest_build_in_window`), so the real start is older: widen the window. |
| `get_build_detail` | One build (one lane of a cycle), like opening a launch: counts, duration and the failing tests grouped by error message. Also `kept` (who [kept the build](./administration.md#data-retention) and why, or null) `tests_removed_at` (set when data retention deleted the tests of an old build) and `steps_removed_at` (set when it removed only the steps of the tests: the rows, errors and history stay, and `include_steps` of `get_test_detail` answers with a `steps_note`). |
| `get_relation_fields` | Discover (`product` and `type` required) available tags, components, teams, and custom field keys (e.g. Region, TicketId) for a product/type before filtering tests. Also returns `group_filters`: the group filters from Settings (for example "Owner", which maps components to owner groups) with their groups and values. |
| `get_tests` | Get individual test results for a build (`build_id`, `product` and `type` are required; get the id from `list_builds`). Filters: `statuses` (a list such as `["FAIL","RERUN_FAIL"]`), name, tag, component, team, custom field key/value, file, path. Use `custom_value` alone for a broad search across all custom fields (e.g. searching for a ticket ID). `group_filter` + `group` keep one group of a Settings group filter (e.g. one owner); every test carries `groups`, an empty list meaning unowned. Returns `total_matching` and pages with `limit` / `offset`. `latest_only` gives one row per test with its final status (a rerun replaces the original run). Each test carries its `relations`, `quarantine`, `assignment` and `investigated` state, `heal` (the Auto-Heal signal for that run), `heal_history_count` and `test_marked_pass_by_heal`. `include_stack_trace` adds the stack trace; `include_context: false` leaves out relations and workflow state for a smaller answer. `limit` is 1–200 (default 50). |
| `get_test_detail` | One test in depth: latest run with the full error and stack trace, relations, quarantine / assignment / investigated state, Auto-Heal status, and run history over the last N builds (`history_runs`, 1–30, default 10) with a flakiness summary (pass and fail counts, status flips, current failure streak). Steps only with `include_steps`. |
| `get_new_failures` | Tests that newly failed in the latest build cycle of a preset. Each failure carries `relations`, `quarantine`, `assignment` and `investigated` state, and `heal` (the Auto-Heal signal for this run) so the AI skips tests that already have an owner, a quarantine or a fix PR. `groups` gives the owner from the Settings group filters (e.g. "Owner"). `skip_incomplete: true` ignores cycles where fewer than 90% of the lanes of the fullest recent cycle ran (a run that stopped early, a lone-lane rerun); they are listed in `skipped_incomplete_cycles`. Each lane in `failed_in_lanes` has a launch `url`. `compact: true` drops stack traces and custom fields for a much smaller response. Each failure has `handled` (quarantined, assigned or investigated by a person); `handled_count` counts them and `only_unhandled: true` returns just the rest. `handled_breakdown` (quarantined, assigned, investigated by a person, only auto-triaged, unhandled) and `error_groups` (all new failures grouped by error message, ids such as session ids ignored; each with handled / unhandled counts, lanes, owner `groups`, teams and sample tests; `error_groups_limit` / `error_groups_offset` page through them, `error_groups_samples` sets the sample tests per group). `new_failures_by_lane` counts the new failures per lane always cover every new failure, so a shared cause shows even with `only_unhandled`. `history_cycles: N` adds `earlier_failures` to each failure: in how many of the N cycles before the compared ones it failed, and the last and first of them (`cycles` counts the latest too: 3 = the latest against the 2 before it). Each failure has `test_url` (the test in the launch of the lane it failed in), and `investigated` also shows `recorded_error`, `auto_triage_match_type` and `auto_triage_source_uid` so a stale auto-triage can be told from a fitting one. |
| `get_quarantined_tests` | Tests [quarantined](./quarantine.md) in a lane (a preset, or product + type): the rule, when, the fail count, the cycle and whether the test is exempt. Active by default; resolved ones (kept 90 days) with `active_only` false. Returns at most 200 per call (`limit`, default 100), newest first: `total_matching` is the full number and `offset` pages through it. `name` matches the test name or uid across the whole lane. |
| `get_assignments` | Who owns which failing test ([assignments](./assignment.md)). Filter by product, type, state, username, test uid or `since_days`; each item has the failure it was opened for and the latest comments. |
| `get_investigated_tests` | Investigated ([triaged](./test-analysis.md#triage)) tests: cause category, who investigated or whether [auto-triage](./auto-triage.md) did (`auto_triaged` filter), tracking ticket (`tracking`, and `tracking_url` as a link when the issue tracker URL is set in the System settings) and comments. Filter by product, type, uid, `caused_by` or `since_days`. Tells you whether a failure is already known. |
| `get_heal_signals` | List [Auto-Heal](./auto-heal.md) signals, newest first. Filters: product, type, test uid or name, status, dispatch mode (`agent` or `external`), `since_days` (default 30). `compact: true` returns short rows, useful for a week of signals. A signal without a stored lane (started by hand, or old) gets the lane of its build (`lane_from_build`). Lane filters `version`, `team`, `browser`, `device`, `platform`, `stage` match the lane stored on the signal. |
| `get_heal_signal` | One Auto-Heal signal in full: error, analysis, diff, test output, bug report, PR link and the last steps. Long text is truncated. |
| `get_heal_summary` | Auto-Heal for a lane (preset or product and type) over N `days` (default 7): signals by status, flaky self-heals, PRs, auto vs manual, average minutes to finish, top failure groups. |
| `get_heal_exclusions` | The rules that stop Auto-Heal opening signals for matching failing tests (product and type required; expired rules only with `include_expired`). Explains why a failing test has no signal. |
| `get_insights_quarantine` | The Quarantine insights for a period (`since`, `until`, default the last 7 days; `product`, `type`; `tz_offset`): tests in quarantine now, entered and left, how stays ended, time in quarantine, rules and how often their releases come back, repeat offenders, longest stays, per lane. `group_by` `team` or `component` adds `byGroup` (current and in-period counts per team or component, from the test relations). |
| `get_insights_triage` | The Triage insights for a period: triage rows on record, created in the period, auto vs manual and how auto-triage matched, causes, people, expired and expiring auto-triages. A snapshot and a creation count: a triage has no end date, so there is no time to triage. Takes `group_by` like quarantine. |
| `get_insights_assignment` | The Assignment insights for a period: open now, assigned in the period (resolved, unassigned), how long open work has waited, workload per assignee, longest waits. A snapshot, never a time to resolve: an assignment has no closing date. Takes `group_by` like quarantine. |
| `get_insights_overlap` | Tests that several workflows hold at once (in quarantine, with an open assignment, with a triage in effect). A snapshot of now: only `product` and `type`. |
| `get_insights_speed` | Test durations for a period (sampled unless `exact` is true) (median and p90, tests by speed, runs per day) and the tests that got slower: median at least 1.5 times and 1 second more than in the period of equal length before, with 3 or more runs in each. Also the slowest tests and a row per lane. |
| `get_insights_flaky` | Flaky candidates for a period (sampled unless `exact` is true): tests with 5 or more runs that flip between pass and fail at least twice, with at least one failure and a fail rate under 90%. Each says whether it is in quarantine now and in how many builds it failed first and passed on a retry (`retryRecovered`). `recoveredByRetry` lists tests recovered by retry in 2 or more builds that are not candidates. |
| `get_insights_ai_accuracy` | AI root cause category against the cause a person recorded, as a grid. The human cause is free text, so there is no single match percentage. Needs the `auto-triage` licence feature. |

The `get_insights_*` tools call the same functions as the [Insights](./insights.md#mcp-tools) page (`/api/insights/*`), so the page and an MCP client show the same numbers. On a community licence a period is limited to 31 days, as in the UI. `get_insights_flaky` and `get_insights_speed` also take `exact: true` to read every build instead of a sample. Every `get_insights_*` answer has `truncated`: `true` when a read hit its limit (50,000 records, or 20,000 builds for flaky and speed), so the numbers cover only part of the data. Check it before trusting a count; see [When the numbers are partial](./insights.md#when-the-numbers-are-partial).

All MCP tools are read-only. They cannot trigger a run, assign, quarantine, investigate or exclude anything, and the Auto-Heal tools cannot trigger or change a signal; use the UI or the REST API for that.

#### Time windows

`list_builds`, `search_builds`, `get_statistics`, `search_statistics` and `get_failure_summary` take a time window on the build start time:

| Argument | Meaning |
|---|---|
| `since_hours` | Builds that started in the last N hours (`24` = last day). |
| `since` | Builds that started at or after this ISO 8601 time. |
| `before` | Builds that started before this ISO 8601 time. |

For "today" in your own time zone give a full ISO time with the offset (`2026-11-20T00:00:00-05:00`). A date without an offset is read as UTC. An invalid date returns an error. The cycle limits of the tools still apply (for example 10 cycles for `list_builds`).

#### Pass rate and quarantine

`get_statistics` and `search_statistics` return the pass rate with and without quarantined tests:

- `pass_rate` = pass ÷ total.
- `pass_rate_excl_quarantine` = (pass − `quarantined_pass`) ÷ (total − `quarantined_total`). This is the number the UI shows when quarantined tests are hidden (the default).
- Quarantine is the list **as it is now** (active records of the lane), not the list as it was when the run happened. Re-reading an old week gives a different number if the quarantine list has changed since.
- A test counts once per run by its newest result; a rerun that passes counts as a pass. `WARNING` results are in the total and in neither pass nor fail. A lane with no tests has `did_not_run: true` and is left out of every total. Every answer repeats these rules in `counting_rules`.

Ask for a **snapshot** by leaving out the dates (the latest cycles, `cycles` 1–10). Ask for a **past period** with `from` and `to` (`YYYY-MM-DD`, Toronto time, `to` is the whole day, no cycle cap):

| Argument | Meaning |
|---|---|
| `from`, `to` | First and last day, Toronto time. They win over `since` and `before`. |
| `group_by` | `cycle` (default for a snapshot), `day` (default when a date is given) or `week` (Sunday to Saturday). |
| `exclude_skipped` | `true` takes skipped tests out of every total and rate. |
| `summary_only` | `true` returns the combined numbers only (no lanes, no groups). |
| `skip_incomplete` | `true` leaves out runs that stopped early: a cycle where fewer than 90% of the lanes of the fullest cycle ran (a run still in progress at night, a lone-lane rerun). A snapshot then returns the latest **complete** cycles. The skipped ones are listed in `skipped_incomplete_cycles` with their lane count. The 90% is measured against the cycles read, not against the preset. |
| `preset` | One name, or a list to merge, for example the UI and the API nightly. |

A day or week is the **sum** of its cycles (total pass ÷ total tests), not an average of the rates. A cycle (one night) belongs to the Toronto day or week its **first lane** started in, and is always counted whole: a night that runs past midnight is not cut in two. Each period has `groups`, the same sums per product and type (for example UI versus API). A cycle that ran only some of its lanes still counts in the sum, so check `cycles` and the `warning` of the cycle list when a rate looks off.

##### Examples

In the examples `<preset>` is the name of one of your saved presets (`list_presets` shows them). The numbers are sample results.

**Last night, without quarantined tests**

> *"Using the `<preset>` preset, what was the pass rate of the last run, with quarantined tests left out?"*

The AI calls `get_statistics` with `preset: "<preset>"` and `cycles: 1`, and answers from `combined`:

```json
{
  "total": 976, "pass": 905, "fail": 71,
  "quarantined_total": 61, "quarantined_pass": 10, "quarantined_fail": 51,
  "pass_rate": 92.7,
  "pass_rate_excl_quarantine": 97.8
}
```

Every lane in the same answer has the same fields, so "which lane is the weakest?" is answered from the same call (in this sample the weakest lane is 93.4% raw and 97.2% without quarantine).

**One week, one number**

> *"Using the `<preset>` preset, what was the pass rate for the week of Nov 15 to Nov 21 with quarantined tests excluded? Combined numbers only."*

The AI calls `get_statistics` with `preset: "<preset>"`, `from: "2026-11-15"`, `to: "2026-11-21"`, `group_by: "week"` and `summary_only: true`. The week is one entry of `periods`:

```json
{
  "period": "2026-11-15", "to": "2026-11-21", "cycles": 6,
  "total": 5848, "pass": 5282, "fail": 566,
  "quarantined_total": 385, "quarantined_pass": 52,
  "pass_rate": 90.3,
  "pass_rate_excl_quarantine": 95.7
}
```

`pass_rate_excl_quarantine` is (5282 − 52) ÷ (5848 − 385) = 95.7%. It is the sum of the six nights, not an average of six rates.

**A trend over several weeks**

> *"Using the `<preset>` preset, show the pass rate per week for the last two weeks, with and without quarantined tests."*

`from` and `to` give the two weeks and `group_by: "week"` gives one entry per Sunday-to-Saturday week. A week that is only partly inside the dates (the first and the last) covers only the nights that fall inside them:

| Week | Nights | Raw | Without quarantine |
|---|---|---|---|
| Nov 8–14 (only Nov 11–14 asked) | 5 | 88.8% | 94.4% |
| Nov 15–21 | 6 | 90.3% | 95.7% |
| Nov 22–28 (so far) | 2 | 93.5% | 98.7% |

**UI and API together**

> *"Using the `<UI preset>` and `<API preset>` presets, what was the combined pass rate last week, and the pass rate of each?"*

The AI passes both presets (`preset: ["<UI preset>", "<API preset>"]`). The period holds the combined numbers, and `groups` repeats them per product and type, so the UI and the API each have their own `pass_rate_excl_quarantine`.

**Failures nobody has analyzed**

> *"Using the `<preset>` preset, how many failing tests from last week has nobody analyzed? Skip the quarantined ones."*

The AI calls `get_statistics` with `preset: "<preset>"`, `from: "2026-11-15"`, `to: "2026-11-21"`, `group_by: "week"` and `include_failure_analysis: true`:

```json
{
  "period": "2026-11-15", "to": "2026-11-21", "cycles": 6,
  "fail": 566, "quarantined_fail": 333,
  "failed_investigated": 219, "failed_auto_triaged": 21,
  "failed_unanalyzed": 14,
  "failed_unanalyzed_distinct": 10
}
```

566 failures = 333 quarantined + 219 with an investigation (21 of them automatic) + 14 without one. `failed_unanalyzed` adds up the runs, so a test that fails on three nights counts three times. `failed_unanalyzed_distinct` counts each test once (here 10 different tests). Without `summary_only` the period also has `unanalyzed_tests`: the first 50 of them with uid, name, and `failed_in` (how many lane runs it failed in). A test counts as analyzed when it has an investigation, by a person or an automatic triage. Assigned is not analyzed, and quarantined failures are left out. Both are read as they are now.

**Other questions the same tool answers**

- "Using the `<preset>` preset, what was the pass rate per day for the last 10 days?": `from` / `to` with `group_by: "day"` (no 10-cycle cap).
- "Using the `<preset>` preset, what was the pass rate without counting skipped tests?": add `exclude_skipped: true`.
- "What does the `<preset>` preset cover?": `list_presets` returns the lane filters (product, type, browser, platform, team, device).

Every answer repeats how it counted in `counting_rules`. A reminder: nothing is stored. Every answer is computed from the data and the preset as they are now, so a week read again later can change if tests were quarantined or released, investigations were added, or lanes were removed in between (a deleted lane disappears from every past week). Write a number down when it must not change.

#### What failed today on a lane

Without the UI, the usual chain is:

1. `list_products` (or `list_presets`) to find the lane.
2. `get_failure_summary` with `since_hours: 24` and `group_by` set to what you care about (`error_message`, `component`, `team`, `tag`, `file`, `lane`, or `custom` with `custom_key`). Narrow it with `component`, `relation_team` or `tag`.
3. `get_tests` with the `build_id` from `list_builds` and `latest_only: true` for the full list of one build, or `get_test_detail` for one test's history and failure.
4. `get_quarantined_tests`, `get_assignments` and `get_investigated_tests` to see what is already known or owned.

`get_failure_summary` takes the final status of each test per build (reruns win), the same rule as the pass/fail counts. A test that failed earlier in the window but passes in its newest run has `still_failing: false`. A test with several components, teams or tags is listed under each of them. It reads at most `max_builds` builds (default 100) and 5000 failing tests; the result says when it was cut.

Quarantine is matched on test uid and lane, not on the quarantine scope (version, team, browser and so on), so a test quarantined for one browser shows as quarantined in every lane of the product and type.

What the MCP server does not cover: dashboards and their widgets, the audit log and settings. The Insights page is covered by the `get_insights_*` tools, except Auto Heal insights, which use the heal tools.

The `heal` field follows the same rule as the UI: it is the signal opened for **this** test run. Signals from earlier builds of the same test are only counted in `heal_history_count` (with the newest in `heal_history_latest`). `test_marked_pass_by_heal` is `true` when the test is a rerun that now passes and its heal signal is `completed`, which means auto-heal most likely set the pass. It is inferred, because a person marking a pass by hand looks the same on the test itself. Signals are kept for 90 days.

The AI chains tool calls automatically — for example, it calls `list_presets` to get valid preset names, then `list_builds` to find the latest build, then `get_tests` to fetch failures — without you specifying IDs manually.

### Example Queries

- "Show me the latest nightly build results"
- "What's the pass rate trend for the PythonAPI preset over the last 20 builds?"
- "Find all failing tests for region EU in the latest nightly run"
- "Search for PROJ-123 across all tests"
- "Show me tests tagged with Payment Auth/Capture that failed on Safari"
- "List all builds for product PLAYWRIGHT on STAGE"
- "Which builds have failures today?"
- "What failed in the last 24 hours on the Checkout UI lane, grouped by component?"
- "Which failing tests in the latest build are not quarantined, assigned or investigated yet?"
- "Is this test flaky? Show me its last 20 runs."
- "What products and build types reported builds this week?"
- "Which of the new failures already have an auto-heal PR?"
- "How did auto-heal do on the nightly preset this week?"
- "Why does this failing test have no auto-heal signal?"
- "Show me all tests that timed out in the last regression run"

---

## Root Cause Categories

| Category | Description | Common examples |
|---|---|---|
| **Code Defect** | A bug in the application under test | Null pointer, assertion mismatch, wrong HTTP status code |
| **Test Flakiness** | The test itself is unreliable | Race condition, hard-coded sleep, non-deterministic test data |
| **Environment Issue** | Infrastructure or environment problem at runtime | Service unavailable, DB connection failure, out-of-memory |
| **Configuration Error** | Wrong config value or missing setting | Wrong base URL, missing env var, misconfigured timeout |
| **Test Data Issue** | Bad or missing test data | Missing fixture, stale seed data, data isolation failure |
| **Infrastructure Issue** | CI/CD or platform-level problem | Disk full, network partition, container OOM kill |

---

Next: [Administration →](./administration.md)
