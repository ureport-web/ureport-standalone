---
sidebar_position: 8
title: Auto-Triage
description: Automatically propagate triage notes across builds in UReport. Match failures by token, exact message, or stack trace to carry investigation context forward without manual re-triaging.
---

# Auto-Triage

:::tip[See it in a story]
How assignment, triage, quarantine and auto-heal fit together is walked through in [Life of a Failing Test](./failure-lifecycle.md).
:::

Auto-Triage automatically propagates triaged failure investigations to new failing tests with matching tokens, error messages, or stack traces — without any manual triage needed.

**The problem it solves:** one broken dependency often fails dozens of tests with the same error. Without auto-triage someone has to [triage](./test-analysis.md#triage) each one. With it, you triage `checkout/pay-btn` once ("Defect, PROJ-1234"), and every other test that fails with the identical error in `nightly-regression` is labelled the same way on the next build, so the failure list shows what is genuinely new.

:::info[Licence and plugin]
Auto-Triage is delivered by the `auto-triage` plugin and needs the `auto-triage` licence feature. If the plugin is missing, **Apply** reports "Plugin not installed".
:::

---

## What It Does

When a build completes with failing tests, auto-triage checks whether any of those failures match a known investigation (see [Triage](./test-analysis.md#triage)) — identified by failure token, error message, or stack trace.

If a match is found, UReport automatically creates an investigation record for the new failing test, copying the **cause** and **tracking number** from the source. The new record is tagged as auto-triaged (it shows under the **Auto-triaged** filter of **Tests → Triaged**) and has a configurable expiry (TTL) — after which the match is considered stale and the test will be re-evaluated on the next build.

Auto-triage covers tests that share the same failure pattern across different test IDs, suites, or builds. Once a root cause has been investigated once, all future tests with the same failure are labelled automatically.

**Key properties:**

- Fires automatically after every build completion — no action needed (it is switched off per lane until you enable it)
- Copies cause and tracking info from existing investigations
- When it finishes, [Auto-Heal](./auto-heal.md) runs for the same build, so heal signals already take the new auto-triage records into account
- Message and stack trace matches expire after a configurable TTL (default 5 days). Token matches and promoted matches have no review period, but nothing lasts for ever: every record stops covering its test once it is older than the **Source age limit** (30 days by default)
- Only a person's triage is a source. An auto-triage record is never used to create another one, so a failure cannot stay hidden with nobody looking at it again

---

## Auto-Triage vs Quarantine

|                         | Auto-Triage                                               | Quarantine                                               |
| ----------------------- | --------------------------------------------------------- | -------------------------------------------------------- |
| **Purpose**             | Label a test with a known root cause                      | Exclude a persistently failing test from the pass rate   |
| **Trigger**             | Failure pattern match (token / message / stack trace)     | Failure frequency threshold (total / consecutive / rate) |
| **Effect on pass rate** | None — the test still counts as failed                    | Test is excluded from the pass rate calculation          |
| **Expiry**              | Yes — auto-triage matches have a TTL                      | No — quarantine is active until resolved or exempted     |
| **Input required**      | At least one manual investigation with a matching failure | No manual input — fully rule-driven                      |

Auto-triage and [Quarantine](./quarantine.md) can both apply to the same test at the same time. They are independent features. Who owns a failure is a third, separate question, answered by [Assignment](./assignment.md): see [Life of a Failing Test](./failure-lifecycle.md) for how the three combine.

---

## Enable and Configure

Auto-triage is configured per product lane (see [Product Lanes](./getting-started.md#product-lanes)): go to **Settings → Product lanes**, edit the lane and use the **Auto-Triage** section (a new lane must be saved first). Switch **Enable Auto-Triage** on, then set the two values below. Opening the **Auto Triage** panel on Launches while the lane has it off only shows an "Auto-triage is not enabled" message that points here.

| Setting                     | Default | Description                                                                                                                                                                                                                                                                                                                                                   |
| --------------------------- | ------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Enabled**                 | Off     | Master switch. Auto-triage does not run unless this is on.                                                                                                                                                                                                                                                                                                    |
| **Review TTL (days)**       | 5       | How long a message or stack trace match remains valid. After this many days, the auto-triage record expires and the test becomes eligible for re-triage. Range: 1–365.                                                                                                                                                                                        |
| **Source age limit (days)** | 30      | Controls two things: (1) how far back to look for source investigations when matching new failures, and (2) how old an existing triage record can be before it no longer counts as active coverage — the test becomes eligible for re-triage and **Auto-Heal signals**. No record covers a test for longer than this, whatever its TTL. Range: 1–180. |

:::info[Source age limit vs Analysis Since Days]
These two settings form a hierarchy:

- **Analysis Since Days** (**Settings → System Settings → General**, global) — the overall horizon for all analysis: how far back build history, charts, and trend views can look. This is the ceiling for everything.
- **Source age limit** (lane Auto-Triage section, per lane) — a narrower, stricter subset of that horizon, applying only to automated decisions. Automated pattern matching and coverage enforcement should be conservative — using very old records risks propagating stale failure patterns as false positives.

In practice, set **Source age limit ≤ Analysis Since Days**. For example: Analysis Since Days = 60, Source age limit = 30 means you can browse 60 days of history manually, but auto-triage and auto-heal only act on investigation records from the last 30 days.
:::

---

## TTL by Match Type

| Match type                  | Expires?       | Default behaviour                                                                                                    |
| --------------------------- | -------------- | -------------------------------------------------------------------------------------------------------------------- |
| **Token** (`token`)         | No review period | Has no Review TTL. Token matches are highly reliable — based on a failure fingerprint generated by the test reporter. It stops covering its test once older than the Source age limit. |
| **Error message** (`exact`) | Yes            | Expires after Review TTL days.                                                                                       |
| **Stack trace** (`stack`)   | Yes            | Expires after Review TTL days.                                                                                       |
| **Promoted match**          | No review period | A message or stack match promoted by a person. Treated like a token match: no Review TTL, but still limited by the Source age limit. |

:::tip
Set Review TTL to a low value (e.g. 3–5 days) for suites with dynamic error messages. Use a higher value (e.g. 14–30 days) for stable messages like assertion errors that rarely change wording.
:::

---

## Matching Logic

For each failing test, auto-triage tries three lookups in priority order. The first match wins.

### Step 1 — Token Match (highest priority)

If the test has a failure token, it is looked up in the token map. Token matches are the most reliable — a token is a fingerprint of the failure generated by the test reporter, so the same underlying failure in a different test UID gets the same token. Every source investigation that has a token feeds the token map, whatever its Compare By strategy. TTL: permanent.

### Step 2 — Error Message Match (exact)

If no token match, the full error message is compared **exactly** against the message map. Punctuation, whitespace, and casing must match exactly. The message map is built only from sources triaged with the **Failure Message** Compare By strategy (or with none set). TTL: expires after Review TTL.

### Step 3 — Stack Trace Match (exact)

If no message match, the full stack trace is compared exactly against the stack map. The stack map is built only from sources triaged with the **Token & Stack Trace** Compare By strategy (`COMPARE_BY_MIXED`, or the legacy `COMPARE_BY_STACK_TRACE`). TTL: expires after Review TTL.

If no match is found at any step, the test is left uninvestigated — it will be checked again on the next build.

Each of the three maps holds at most 300 patterns, taken from the most recent sources first. In a lane with very many distinct investigations the oldest ones may therefore not be used.

:::tip[Pick the Compare By strategy that fits]
Choose **Failure Message** when the error text is stable (`Expected element .pay-btn to be visible`). Choose **Token & Stack Trace** when the text varies (a session id or timestamp in the message) but the failure fingerprint or stack stays the same.
:::

---

## Source Investigation Validity

Auto-triage builds its match maps from the **manual** investigations (see [Triaged tests](./test-analysis.md#triage)) of the same product/type, created within the source age limit window. Auto-triage records are never sources.

| Source type                                         | Valid as source? | Notes                                                                        |
| --------------------------------------------------- | ---------------- | ---------------------------------------------------------------------------- |
| Manual investigation, within source age limit       | Yes              | A recent human-created investigation is used as a source.                    |
| Manual investigation, older than source age limit   | No               | Treated as stale — excluded from matching and coverage.                      |
| Any auto-triage record (token, message, stack or promoted) | Never     | A copy is not a new decision by a person. Using it as a source would let a failure keep itself covered with nobody looking at it again. |
| Fuzzy match (similarity < 100%)                     | Never            | A triage created with **Similarity Matching** below 100% is never used as a source: fuzzy matches cannot be safely replicated by exact lookup. |

In practice: a failure keeps being matched only while a person's triage of it is younger than the source age limit. When it ages out, new failing tests of that kind show as untriaged and need a person to triage them again. That is on purpose: a triage should not hide a failure for ever.

---

## Expired Source Handling

An auto-triage record is time-limited twice over: by its own Review TTL, and by the Source age limit. Whichever comes first ends it. Records with no review period (`ttl: -1`, token matches and promoted matches) are ended only by the Source age limit.

A test that has an active auto-triage record is still considered investigated — it won't be re-triaged until the record ends.

### When is a test already investigated?

The automatic trigger and the manual trigger use the same rule. A failing test is skipped (already investigated) when it has an investigation that is:

| Existing investigation                                           | Covers the test?                               |
| ---------------------------------------------------------------- | ---------------------------------------------- |
| Promoted or token match (`ttl: -1`), newer than the source age limit | Yes                                        |
| Manual, newer than the source age limit                          | Yes                                            |
| Manual, older than the source age limit                          | No — stale, the test can be auto-triaged again |
| Auto-triage, TTL not elapsed and newer than the source age limit | Yes                                            |
| Auto-triage (any ttl), TTL elapsed or older than the source age limit | No                                        |

---

## Automatic Trigger Sequence

Runs automatically after every build's status calculation:

1. **Build completes** — status is calculated
2. **Failing tests identified** — all tests with `status = FAIL` are collected (`SKIP` tests are not auto-triaged)
3. **Rerun exclusion** — tests that passed on retry (`status = PASS, is_rerun = true`) are excluded
4. **Coverage check** — tests that already have a valid investigation are skipped (see [When is a test already investigated?](#when-is-a-test-already-investigated))
5. **Match and create** — eligible tests are matched against the source pool; matches result in auto-triage records being created or refreshed (one auto-triage record per test and lane; a refresh restarts its TTL)
6. **Hand over** — [Auto-Heal](./auto-heal.md) is triggered for the build once auto-triage has finished (even when nothing matched)

Auto-triage is fire-and-forget — it never blocks the build result. If it is not enabled for the lane, steps 4 and 5 do nothing.

---

## Manual Trigger

From the **Launches page**, click the **robot icon** in the toolbar (tooltip **Auto Triage**, next to the lock and bell icons) to open the Auto Triage panel. It shows how many failing tests are not yet triaged (failing tests of the lanes in view, status FAIL or RERUN_FAIL, with no investigation) and a collapsible **How does auto-triage work?** explanation. The lane must have auto-triage enabled.

**Step 1 — Preview:** Click **Preview** to scan failing tests against the source pool. The results table shows each match — test name (click it to see the error and stack trace), matched investigation with its ticket link, cause, match type (**Token**, **Exact Message** or **Stack Trace**), and a **Promote** checkbox (a lock icon for token matches, which skip the review period). No records are created yet. If nothing matches, the panel shows how many source patterns were loaded, which helps to see whether the sources are too old or too few. **Re-Preview** runs the scan again.

**Step 2 — Apply:** Review the matches. Check **Promote** on any message or stack match you want to promote immediately. Click **Apply All (N)**, or tick rows and click **Apply (N)** to apply only those, to create the auto-triage records.

Manual trigger is useful when you just created a new investigation and want to immediately propagate it to other failing tests, or when you want to preview and selectively apply matches before relying on the automatic trigger.

### API

The panel calls `POST /api/investigated_test/auto-triage` with `product`, `type`, the `tests` to match (`uid`, `name`, `token`, `errorMessage`, `stackTrace`) and optional `promoteUids`. It is a dry run unless you pass `dryRun=false`. See the API reference for the full schema.

---

## Promoting a Match

Promotion converts a time-limited message or stack match (TTL > 0) into one with no review period (TTL = -1). It does **not** make it permanent: it still stops covering its test once it is older than the **Source age limit**.

| When               | How                                                                                                                                                                                            |
| ------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **At apply time**  | In the manual trigger preview table, check the **Promote** checkbox before clicking Apply. Token matches already skip the review period and show a lock icon instead.                                  |
| **After creation** | Go to **Tests → Triaged** and pick the **Auto-triaged** filter. Each message/stack match shows a **Promote** button (admins only). Under **Bulk actions by source investigation**, **Promote all** promotes every match of one source and **Undo all** removes all auto-triages created from it. |

A promoted record:

- Has no review TTL (TTL = -1)
- Still stops covering its test once it is older than the Source age limit
- Is not a source for future matches (only manual triages are)
- Is treated identically to a token match in terms of expiry

:::tip
Promote matches for failures caused by long-lived infrastructure issues or known external dependencies. This keeps the match through the Review TTL. If the cause is still there when the Source age limit passes, triage it by hand again so the failure is reviewed.
:::

---

## Reruns Exclusion

Auto-triage skips tests with `status = PASS, is_rerun = true`. If a test failed but passed on retry, there is no need to propagate a prior failure investigation. Only tests that are still failing at the end of all retry attempts are candidates.

---

## Why Wasn't My Test Auto-Triaged?

Work through this list:

1. **Is it enabled?** The lane's **Auto-Triage** section must be switched on (**Settings → Product lanes**).
2. **Is the status FAIL?** `SKIP` tests and tests that passed on a retry are not candidates.
3. **Is it already covered?** A manual triage newer than the source age limit, an unexpired auto-triage, or a promoted/token record newer than the source age limit covers the test (see [When is a test already investigated?](#when-is-a-test-already-investigated)).
4. **Is there a source?** Open **Tests → Triaged**: a manual triage of the same failure must exist, be newer than the source age limit, and not be a fuzzy (below 100% similarity) triage.
5. **Do the values match exactly?** The message or stack must be identical, and the source must use the matching Compare By strategy. Dynamic text (ids, timestamps) breaks exact message matching, so use **Token & Stack Trace** for those.
6. **Was the source an auto-triage?** Auto-triage records never seed matches. Only a person's triage does.

The Auto Triage panel on Launches (**Preview**) runs the same matching on demand and reports how many source patterns it loaded.

:::note[Scope filter (API only)]
The lane settings can also hold `auto_triage_settings.scope_filter.relations`, a list of relation conditions that limits auto-triage to tests whose [Test Relations](./test-analysis.md#test-relations) match (same AND / OR behaviour as in [Notifications](./notifications.md#and-vs-or-logic)). The UI does not show this setting; it is set through the settings API.
:::

---

## Seeing Auto-Triage Results

- **Tests → Triaged** with the **Auto-triaged** filter lists every auto-triage record and its source.
- [Insights](./insights.md#triage) shows how many triages were auto vs manual, how auto-triage matched, and which auto-triages are expired or about to expire.
- Through [MCP](./ai-analysis.md#mcp-server), `get_investigated_tests` says whether an investigation was automatic (`is_auto_triaged`, `auto_triage_match_type`, `auto_triage_source_uid`), `get_new_failures` marks failures that only have an auto-triage as not handled by a person, and `get_insights_triage` returns the Triage insights.

---

## Worked Example

**Settings:** Enabled, Review TTL = 5 days, Source age limit = 90 days.

**Existing investigations (sources):**

| Source UID           | Type   | Token        | Error message                             | Caused by                | Tracking  |
| -------------------- | ------ | ------------ | ----------------------------------------- | ------------------------ | --------- |
| checkout/pay-btn     | Manual | —            | `Expected element .pay-btn to be visible` | UI regression            | PROJ-1234 |
| auth/login-flow      | Manual | `tok_abc123` | —                                         | Infra: auth service down | OPS-777   |
| search/results-count | Manual | —            | `AssertionError: expected 10 but got 0`   | Data seed missing        | QA-42     |

All three are manual triages made within the last 90 days.

**Build B20 fails. Failing tests after rerun exclusion:**

| Test UID          | Token        | Error message                             | Already investigated? |
| ----------------- | ------------ | ----------------------------------------- | --------------------- |
| cart/add-item     | —            | `Expected element .pay-btn to be visible` | No                    |
| checkout/confirm  | `tok_abc123` | —                                         | No                    |
| search/pagination | —            | `AssertionError: expected 10 but got 0`   | No                    |
| auth/logout       | —            | `Timeout after 5000ms`                    | Yes (active manual)   |

**Matching:**

- **cart/add-item** — no token; message matches `checkout/pay-btn`. Type: `exact`. Auto-triage created: cause = "UI regression", tracking = PROJ-1234, TTL = 5 days.
- **checkout/confirm** — token `tok_abc123` matches `auth/login-flow`. Type: `token`. Auto-triage created: cause = "Infra: auth service down", tracking = OPS-777, TTL = -1 (no review period).
- **search/pagination** — no token; message matches `search/results-count`. Source is a manual triage. Type: `exact`. Auto-triage created: cause = "Data seed missing", tracking = QA-42, TTL = 5 days.
- **auth/logout** — already investigated (active manual record). Skipped entirely.

**After 5 days:** The `cart/add-item` and `search/pagination` auto-triage records expire. On the next build where these tests fail, they are re-evaluated. If `checkout/pay-btn`'s manual investigation still exists, is still within the source age limit (90 days here), and the error message is the same, they will be re-triaged automatically.

`checkout/confirm` is not affected by the 5 days — a token match has no review period. It stops applying once it is older than the source age limit (90 days here). After that, if the test still fails and no manual triage from the last 90 days matches, it shows as untriaged.

---

Next: [AI Analysis →](./ai-analysis.md)
