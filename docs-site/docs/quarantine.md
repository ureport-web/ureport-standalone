---
sidebar_position: 7
title: Quarantine
description: Automatically suppress flaky tests in UReport with quarantine rules. Define failure thresholds, build windows, and auto-resolve conditions to keep your failure list focused.
---

# Test Quarantine

:::tip[See it in a story]
How assignment, triage, quarantine and auto-heal fit together is walked through in [Life of a Failing Test](./failure-lifecycle.md).
:::

Quarantine automatically isolates consistently failing tests so they stop cluttering the failure list. While quarantined tests are hidden in Launches (the default), they are left out of the totals and pass rate shown there — the team can focus on real failures.

**Example:** `checkout > pay with saved card` in the `checkout-service` / `nightly-regression` lane fails in 3 of the last 10 nightly builds because of a flaky payment sandbox. A rule "Total failures ≥ 3" quarantines it. It disappears from the Launches failure list and the lane's pass rate stops dipping because of it. Three clean nights later it is released automatically.

---

## What Quarantine Does

When a test is quarantined:

- It **still runs** in your test suite
- It is **hidden from the Launches list by default**, and while hidden it is **left out of the totals and pass rate shown in Launches**
- Results stored in UReport are not changed — quarantine only affects what Launches shows
- A **Quarantined** panel (lock icon) with the rule, date and cycle appears in the test detail panel. Dashboard widgets can show quarantined tests by default (widget setting **Show quarantined tests by default**, off by default) and have a lock icon in the header to hide or show them
- Use the **Quarantined Tests** section of the Launches filter menu (**Not Quarantined** (default), **Quarantined Only**, **Both**) to see both the **effective pass rate** (quarantined hidden) and the **real pass rate** (including them). The totals and pass rate follow the filter.
- For a quick flip, use the link next to the test count: **"(9 quarantined, hidden · Show)"** shows them in one click, and once shown it reads **"(quarantined shown · Hide)"** to hide them again. No need to open the filter menu.

This is the key difference between quarantine and triage:
- **Triage** — labels a test as known-failing, but it stays in the list and still counts against the pass rate
- **Quarantine** — hides the test and leaves it out of the pass rate shown in Launches until it is shown again or released

Quarantine does not change CI exit codes or build results: quarantined tests still run and are still reported.

Quarantine is rule-driven and automatic — no one needs to manually flag flaky tests. It also feeds other features: active quarantined tests are skipped by [Notifications](./notifications.md), counted separately in [Insights](./insights.md#quarantine), and returned by the [MCP](./ai-analysis.md#mcp-server) tools `get_quarantined_tests` and `get_insights_quarantine` (and as `pass_rate_excl_quarantine` in `get_statistics`). It sits next to [Assignment](./assignment.md), [Auto-Triage](./auto-triage.md) and [Auto-Heal](./auto-heal.md) in the [failure lifecycle](./failure-lifecycle.md).

---

## Resolve vs Exempt

| Action | Effect | Re-quarantined? | Use case |
|---|---|---|---|
| **Resolve** | Clears the active quarantine flag | Yes — rule will re-quarantine if test keeps failing | "I think this is fixed, let's see if it holds" |
| **Exempt** | Excludes from all quarantine rules | No — evaluator skips exempt tests, for 90 days (the exempt entry is then removed, see [Lifecycle and History](#lifecycle-and-history)) | "This test is known-flaky and we don't care about it" |
| **Un-exempt** | Removes the exemption, restoring eligibility. The entry becomes a plain resolved entry (and its 90-day clock restarts) | Yes — evaluator will re-quarantine if test keeps failing | "We fixed it, let the rule evaluate it again" |

Resolve, Exempt and Un-exempt are done on the [Quarantined page](#using-the-quarantine-page) (admin only). Exempting also ends the current stay, so it writes a history row with `resolved_by = exempt`.

---

## Lifecycle and History

Quarantine keeps two kinds of records for a test:

| Record | What it holds | When it is removed |
|---|---|---|
| **Live entry** | One per test, product and type (not per rule or scope): the current state (active, resolved or exempt), `quarantined_at`, `resolved_at` and the **cycle number** | A resolved or exempt entry is deleted **90 days after `resolved_at`**. An active entry is never deleted by this |
| **History row** | One per quarantine stay that has **ended**: when it started, when it ended, who ended it (`auto`, `manual` or `exempt`), the rule and the cycle number | Never. History has no expiry |

The **cycle number** counts how many times a test has been quarantined: 1 for the first time, 2 for the second, and so on. The Quarantined page shows a badge "N× quarantined" (hover: "Quarantined N times") next to the UID of a test quarantined more than once, with the stays listed as a timeline in the expanded row, and the **Repeat only** toggle lists those tests.

:::note[Quarantined At is the last time a rule matched]
While a test stays quarantined and keeps failing, every build re-evaluates it and the live entry is refreshed (rule and fail counts). **Quarantined At** is not refreshed: it stays the date the stay began, and is set again only when the test is quarantined anew after a resolve. The history row of a stay uses that same date as its start, so the stay lengths in [Insights](./insights.md) are real.
:::

### Example

`checkout > pay with saved card` over six months:

```
Day 1    Fails in 3 of the last 10 builds, so the rule quarantines it.
         Live entry:  active,   quarantined_at Day 1,  resolved_at empty,   cycle 1
         History:     nothing yet (a row is written only when a stay ends)

Day 20   It passes 3 builds in a row, so it is auto-resolved.
         Live entry:  resolved, resolved_at Day 20,                         cycle 1
         History:     row { cycle 1, Day 1 to Day 20, resolved_by auto }

Day 40   It fails again, so the rule quarantines it again. The live entry is reused.
         Live entry:  active,   quarantined_at Day 40, resolved_at REMOVED, cycle 2
         History:     the cycle 1 row is still there

Day 90   An admin resolves it by hand.
         Live entry:  resolved, resolved_at Day 90,                         cycle 2
         History:     two rows (cycle 1 auto, cycle 2 manual)

Day 180  The live entry has been resolved for 90 days, so it is deleted.
         History:     both rows stay

Day 200  It fails again. There is no live entry, so UReport reads the highest cycle in the
         history (2) and creates a new live entry with cycle 3.
```

`resolved_at` is cleared when a test is quarantined again. Otherwise the 90-day expiry would delete an active quarantine.

### What removes quarantine data

| Action | What is removed |
|---|---|
| **90-day expiry** | The live entry of a resolved or exempt test, 90 days after `resolved_at`. This includes an exempt entry: after that the test is no longer exempt and can be quarantined again. History is kept |
| **Delete** on the Quarantine page (admin) | The selected live entries. No history row is written |
| **Purge builds** | When every build of a product and type is purged, all live entries of that product and type are deleted. A partial purge leaves them |

**Data retention and the build window.** A rule looks at the last N builds of a lane, and it reads their test results. Data retention deletes the tests of old builds, so a rule can only look back as far as the tests that are kept. The newest builds of every lane (5 by default) always keep their tests. If a lane's window of builds, or `max_window_days`, reaches further back than that, the Data Retention page warns about the lane. See [Warnings on the page](./administration.md#warnings-on-the-page).

Resolving or exempting a test does not delete anything at that moment: it ends the stay, writes the history row, and starts the 90-day clock on the live entry.

---

## Quarantine Rules

Rules are configured from the **Launches page**. Click the **lock icon** (🔒, tooltip **Quarantine Rules**) in the toolbar to open the rule editor for the current product/type. Quarantine only runs when at least one rule is **enabled**; a rule with a blank scope applies to every lane of the product/type. Each rule has a **Rule Name**, scope, filter (**Name / UID Pattern**, **Relation Conditions**, **Logic**), threshold and **Enabled** toggle.

### Threshold

Defines how many failures trigger quarantine. Both FAIL and SKIP statuses count as failures, and a test's result in a build is its **last** result there, so a test that fails and then passes on retry counts as a pass. Only tests that failed in the current build are evaluated. You switch each condition on or off in the rule editor (at least one must be enabled); with several enabled (OR logic) any single hit is enough to quarantine.

| Mode | Logic |
|---|---|
| **Total failures in window** | Test must fail in at least X builds across the window (X from 1 to 20, default 3). The current build counts as +1, so threshold = 3 means 2 failures in the history window + the current build. |
| **Consecutive failures** | Test must fail (FAIL or SKIP) in the last X builds in a row. The current build counts as the final +1. A single pass or absent result resets the streak. |
| **Failure rate (%)** | Failures ÷ number of builds in the qualifying window must be ≥ the configured % (1 to 100, default 25). Builds where the test did not run count as non-failures in the denominator. The current build is **not** counted in the percentage — it only determines which tests are candidates (must have failed in current build to be evaluated). |

### Auto-Resolve

**Resolve after (consecutive passes)**: how many passes in a row clear quarantine (1 to 20). Default: **3**. Evaluated on every new build.

- FAIL and SKIP both count as failures — only PASS counts as a pass
- If a test is absent from a build (not run), that build is **skipped** — the streak is not broken and continues from the next build where the test ran
- If a test fails or is skipped, the pass streak resets to zero
- **Min Pass Rate does not apply to auto-resolve** — all recent builds are counted, including low-health builds. This ensures tests that pass consistently in a failing suite are still resolved correctly.
- The streak is counted over the **current build plus the last N builds of the same lane**, where N is the **Rolling window (builds)**. A *Resolve after* value larger than N + 1 can therefore never be reached.
- Auto-resolve only runs while the lane has at least one **enabled** rule. Disabling every rule freezes active quarantines until you resolve them by hand or re-enable a rule. The rule used is the one that quarantined the test (or the first enabled rule if it was deleted), and it is skipped when the current build is outside that rule's scope.

### Scope & Filter

Limit which builds and tests the rule applies to:

- **Scope fields**: version, team, browser, device, platform, platform_version, stage, and custom parameters (extras)
- **Name pattern**: case-insensitive regex matched against the test UID (a rule with an invalid regex is skipped and logged)
- **Relation filters**: match by tags, teams, components or custom fields from [Test Relations](./test-analysis.md#test-relations), combined with **Logic** AND / OR (same behaviour as in [Notifications](./notifications.md#and-vs-or-logic))

---

## Build Window Settings

Each product lane has four global controls for the qualifying window. They are at the top of the rule editor (**Save settings** button) and apply to all rules of the lane.

| Setting | Default | Range | Effect |
|---|---|---|---|
| **Rolling window (builds)** | 10 | 1 to 50 | How many recent qualifying builds to evaluate. Only builds with a pass rate at or above Min Pass Rate are counted. |
| **Min pass rate (%)** | 70 | 50 to 100 | Builds below this pass rate are excluded from the qualifying window, and a rule does not run at all when the **current** build is below it. Prevents mass quarantines during environment outages. |
| **Min qualifying builds** | 0 (disabled) | 0 to 50 | A rule is skipped unless at least this many qualifying builds exist. Prevents false quarantines for new suites with limited history. |
| **Max window age (days)** | 0 (disabled) | 0 to 365 | Builds older than this (counted back from the current build) are excluded regardless of window size. |

The window is made of earlier, non-archived builds of the same lane (same product, type and the current build's own version, team, browser, device, platform, stage and extras). UReport looks at the most recent builds (up to twice the rolling window, at most 100) and then drops the ones below Min pass rate, so after many unhealthy builds the window can hold fewer builds than the rolling window.
:::info
**Total and Consecutive modes:** The current build always counts as +1. For threshold = 3 total, the test needs 2 failures in the qualifying window plus the current build. For consecutive = 5, the test needs 4 consecutive failures in the window (most recent first) plus the current build.

**Ratio mode:** The current build is NOT counted in the percentage. The ratio is calculated from the qualifying window only.
:::

---

## Low Pass Rate Suites

If your suite always has a low pass rate, each rule has an optional **Min pass rate override (%)** (switch it on in the rule editor, 0 to 100) that replaces the global threshold for that specific rule.

| Setting | Effect |
|---|---|
| No override | Uses the global Min Pass Rate for both the current-build guard and qualifying window filter |
| Override = 40 | Rule evaluates even when current build is at 40%; past builds below 40% excluded from window |
| Override = 0 | Guard fully disabled — rule always evaluates; all past builds count regardless of pass rate |

:::tip
Use override = 0 for suites where many tests are unmaintained or consistently failing — e.g. nightly regression suites on staging. The global setting still protects other rules.
:::

---

## Broad vs Scoped Rules

| Rule type | Scope defined | Applies to |
|---|---|---|
| **Broad rule** | None (all scope fields empty) | All builds for the product/type. Each build is evaluated against its own scope history — a `team=A` build compares against `team=A` history only. |
| **Scoped rule** | One or more fields set (e.g. `browser = Chrome`) | Only builds where those fields match exactly |

Both types can coexist, but a test has only **one** quarantine record per product and type. If a broad rule and a scoped rule both match the same test, the record is shared: the rule that matched last overwrites its rule name, counts and stored scope.

:::tip
Use broad rules as the default baseline. Use scoped rules to add stricter monitoring for a specific lane (e.g. a browser or environment known to be flakier).
:::

---

## Stored Scope

When a test is quarantined, UReport stores a scope on the resulting record. This controls which builds will later see that test as quarantined in Launches.

| Rule scope | Stored scope on record | Visible on Launches for |
|---|---|---|
| No scope (broad rule) | Exact build values — e.g. `team=payments, browser=chrome, version=1.2` | Only that exact build combination |
| Partial scope — e.g. `team=payments` only | Rule's values, unset fields stored as blank (wildcard) — e.g. `team=payments, browser=<blank>` | All builds with `team=payments`, regardless of browser or version |
| Full scope — e.g. `team=payments, browser=chrome` | Exact rule values | Only `team=payments` + `browser=chrome` builds |

**Blank = wildcard.** A blank field in the stored scope means "this quarantine applies regardless of what value this field has."

---

## Custom Parameters (Extras)

Scope rules to specific `extras` values (e.g. `tenant=acme`, `shard=1`, `datacenter=us-east`):

| Scenario | Rule extras scope | Build extras | Rule runs? | Visible on Launches? |
|---|---|---|---|---|
| Exact match | `tenant=acme` | `tenant=acme` | Yes | Yes (acme builds only) |
| Mismatch | `tenant=acme` | `tenant=globex` | No | No |
| No extras on rule | (none) | `tenant=acme` | Yes (broad) | Yes (stored with build's extras) |
| No extras anywhere | (none) | (none) | Yes | Yes (no extras filtering) |

Custom parameters must be reported by your test reporter and configured in the product lane to appear as scope options.

---

## When the Evaluator Runs

Automatically after every build status calculation (`POST /api/build/status/calculate/{buildId}`, see [Getting Started](./getting-started.md#step-3--finalize-build-status)) — never blocks the build result:

1. **Build completes** — status (pass/fail counts) calculated. Archived builds are skipped.
2. **Rules evaluated** — each enabled rule whose scope fits the build, and whose pass-rate guard allows it, checks all failing UIDs (FAIL or SKIP) in the current build against the historical window. Exempt tests are skipped.
3. **Quarantine or resolve** — tests crossing the threshold are quarantined (or re-quarantined with the next cycle number). Already-quarantined tests with enough consecutive passes are auto-resolved.

Only one evaluation runs at a time per product and type. If another build of the same lane finishes meanwhile, it waits, and when several wait only the newest is evaluated — so with very frequent builds an intermediate build may never be evaluated.

---

## Status Reference

| Badge | Meaning |
|---|---|
| **Quarantined** | Currently quarantined — hidden from Launches and left out of its pass rate by default; the test detail panel shows the rule and cycle |
| **Exempt** | Excluded from all quarantine rules for 90 days, then the exempt entry is removed. Can be un-exempted earlier to restore eligibility |
| **Resolved** | No longer quarantined: it passed enough consecutive builds, or an admin resolved it. It is quarantined again (next cycle) if it keeps failing |

---

## Using the Quarantine Page

Open **Tests → Quarantined** in the left menu (page title **Quarantined Tests**). The status switch has **Quarantined** (default, active entries), **Resolved** (resolved and exempt entries) and **All**. Filter by **Product**, **Type** or **Search UID...**, sort by UID, and use **Repeat only** for tests quarantined more than once. The table shows lane, scope, UID, rule, status, **Quarantined At**, **Failures** (failed builds / window builds when the rule matched) and **Triggered by** (`total`, `consecutive` or `ratio`, hover for the numbers). Expand a row for the cycle history.

**Click the rule name** in the Rule column to view the rule's threshold conditions, resolve-after passes, scope, and name pattern filter (it says so when the rule has since been deleted).

**Actions** (buttons shown to admins only):

| Action | Description |
|---|---|
| **Resolve** (✓) | Marks as resolved. Rule will re-quarantine if test continues failing in future builds. |
| **Exempt** (🚫) | Excludes from all quarantine rules. The exempt entry is removed 90 days later. |
| **Un-exempt** (↩) | Shown on exempt tests. Removes exemption — test becomes eligible for quarantine again. |
| **Delete** (🗑) | Deletes the live entry without a history row. Use **Delete selected (N)** after ticking rows to delete several. |

Resolved tests show only Delete. Exempt tests show Un-exempt and Delete.

---

## Worked Example

**Settings:** Rolling window = 5 builds, Min pass rate = 70%, Resolve after = 3 consecutive passes.

**Rules:**

| Rule | Scope | Condition |
|---|---|---|
| Rule A | (none — broad) | Total failures ≥ 3 |
| Rule B | browser = chrome | Consecutive failures ≥ 3 |
| Rule C | (none — broad) | Failure rate ≥ 60% |

**Build history** (B6 is current build, pass rate 78%):

| Build | Pass rate | Qualifies? | test-login | test-payment | test-search | test-legacy |
|---|---|---|---|---|---|---|
| B5 | 85% | Yes | FAIL | FAIL | FAIL | FAIL |
| B4 | 40% | **No** (excluded) | FAIL | FAIL | FAIL | FAIL |
| B3 | 80% | Yes | PASS | FAIL | FAIL | FAIL |
| B2 | 75% | Yes | FAIL | FAIL | PASS | FAIL |
| B1 | 90% | Yes | PASS | FAIL | PASS | FAIL |
| B0 | 85% | Yes | PASS | FAIL | PASS | FAIL |
| **B6 (current)** | 78% | Yes | FAIL | FAIL | FAIL | EXEMPT |

Qualifying window = [B5, B3, B2, B1, B0] — B4 excluded (40% < 70%).

**Rule A — Total failures ≥ 3 (broad):**

| Test | Failures in window | +1 current | Total | Result |
|---|---|---|---|---|
| test-login | B5, B2 = 2 | +1 | **3** | Quarantined |
| test-payment | B5, B3, B2, B1, B0 = 5 | +1 | **6** | Quarantined |
| test-search | B5, B3 = 2 | +1 | **3** | Quarantined |
| test-legacy | — | — | — | Exempt — skipped |

**Rule B — Consecutive failures ≥ 3 (chrome builds only), walking window most-recent-first:**

| Test | Streak | +1 current | Result |
|---|---|---|---|
| test-payment | B5(1) → B3(2) → B2(3) → B1(4) → B0(5) | +1 | **6** — Quarantined |
| test-search | B5(1) → B3(2) → B2 **PASS** → streak ends | +1 | **3** — Quarantined |
| test-login | B5(1) → B3 **PASS** → streak ends | +1 | 2 — Not quarantined |

Note: B4 is not in the window, so it does not break the streak for test-payment.

**Rule C — Failure rate ≥ 60% (broad, current build not counted in percentage):**

| Test | Failures in window | Window size | Rate | Result |
|---|---|---|---|---|
| test-payment | 5 | 5 | 100% | Quarantined |
| test-search | 2 | 5 | 40% | Not quarantined (below 60%) |
| test-login | 2 | 5 | 40% | Not quarantined (below 60%) |

**Scope and stored records:** Rule A and C are broad — they store exact build values on each record (only that exact scope combination will see the test as quarantined). Rule B is scoped to `browser=chrome` — stored record has `{ browser: 'chrome', team: '', version: '', ... }` (blank = wildcard), so all chrome builds see it as quarantined regardless of team or version. Remember that a test has one record per lane: test-payment and test-search matched more than one rule here, so the record keeps the data of whichever rule wrote it last.

**Auto-resolve — test-login after being quarantined by Rule A:**

| Build | test-login | Pass streak | Note |
|---|---|---|---|
| B7 | PASS | 1 | Streak starts |
| B8 | NOT RUN | 1 | Build skipped — streak not broken, not incremented |
| B9 | PASS | 2 | Streak continues |
| B10 | PASS | **3** | **Resolved** |

At B10, the evaluator sees 3 consecutive passes (B7, B9, B10 — B8 skipped) and auto-resolves test-login.

---

Next: [Auto-Triage →](./auto-triage.md)
