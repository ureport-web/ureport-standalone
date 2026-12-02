---
sidebar_position: 4
title: Test Analysis
description: Explore and triage test failures in UReport's Launches view. Covers the List, Tree, Timeline and Summary views, filtering, triage, outages, bulk actions, compare mode, reports and export.
---

# Test Analysis

The Test Analysis (Launches) page is the primary workspace for reviewing and triaging test results. It provides flexible view modes, deep filtering, per-test detail, and triage workflows.

**What problem does it solve?** After a nightly run you may have hundreds of failures from a handful of root causes. This page lets you see the whole build, cut it down to the failures that matter, record why each one fails (triage), hand it to someone ([assignment](./assignment.md)), and leave known noise out of the numbers ([quarantine](./quarantine.md)). For how these tools fit together, read [Life of a Failing Test](./failure-lifecycle.md).

## Opening Launches

Open **Launches** from the main menu. With no [product lane](./getting-started.md#product-lanes) chosen, the page shows a table of recent builds; click a build (or pick lanes in the product-lane selector, including a saved [preset](./administration.md#presets)) to open its tests. You can load several lanes at once. The lane chip in the header shows the lane, and a "N lanes" button lists the lanes when more than one is loaded.

**Example:** open `checkout-service / nightly-regression`, add `checkout-service / smoke` from the lane selector, and both lanes load side by side in one list.

---

## View Modes & Filters

### View Modes

Four view modes are available from the view selector at the right of the toolbar. The page opens in List view.

| Mode | Description |
|---|---|
| **List** | Default flat list of all tests. Supports grouping, sorting, and inline actions. |
| **Tree** | Tests organised by folder hierarchy. Click a folder for a summary; click a test to open the detail panel. |
| **Timeline** | Tests plotted on a horizontal time axis sorted by execution time. Useful for spotting slow tests and parallelism gaps. |
| **Summary** | A stand-up view of the failures of every loaded lane. See [Summary View](#summary-view). |

### Filtering Tests

The toolbar above the test list provides layered filtering:

**1. Status Filter** — Click the status icons next to the display-settings button to show or hide tests. The options are Pass, Fail, Skip, Triaged, Outage and Rerun (hover an icon for its name). Several can be active at once. You can choose which statuses are selected when the page loads in **Preferences → Default Status**.

**2. Search** — Type in the **Search tests...** box to filter instantly. It is case-insensitive and matches the test name, the test UID or the status text.

**3. Filters Panel** — Click the funnel button. Sections appear only when they apply to the loaded tests:
- **Show Pinned Only** — restrict the list to your pinned tests
- **Assigned To** — No Filter / Me / Unassigned, plus an "Others..." dropdown to pick another assignee (shown when some test is assigned)
- **Quarantined Tests** — *Not Quarantined* (default), *Quarantined Only*, or *Both* (shown when the lane has quarantined tests). See [Quarantine](./quarantine.md).
- **Agent** — filter by [auto-heal](./auto-heal.md) state (Current, Active, Completed, Historical, Excluded, plus a "More filters..." dropdown for statuses such as Queued, Running, Bug Confirmed, Flaky) and by your own auto reruns. Shown when the lane has heal signals or reruns.
- **Execution Speed** — filter by Fast / Medium / Slow / Very Slow (and N/A when a test has no duration). See [Performance](#performance).

**4. Relation Filters** — If relation attributes are configured, a **Relations** button appears next to the search box and opens one multi-select per attribute (component, team, tag, custom).

**5. Saved Filters** — Save the current filter combination as a named favourite with the star button (it is disabled when no filter is set). Apply a saved filter with the bookmark button, which appears once you have saved one. You can also manage them in **Preferences → Saved Filters**.

Active filters are shown as removable tags in the toolbar info bar, which also shows "N filtered of M tests". Click the × on a tag to clear that filter, or **Clear all**.

**Tip:** to see only what needs a person today, combine *Fail* in the status filter, *Assigned To → Unassigned* and *Quarantined → Not Quarantined*.

### Group By

Open **Display Settings** (the sliders button at the left of the toolbar) and scroll to the **Group By** section (List view only):

| Mode | Description |
|---|---|
| **None** | Default flat list, ungrouped. |
| **Failure Message** | Groups tests by their exact error message text. Useful for identifying clusters with the same root cause. |
| **Triage Tracking Number** | Groups triaged tests by their linked ticket number (e.g. JIRA-1234). Unlinked failures are omitted. |
| **Triage Creation Date** | Groups triaged tests by the calendar date the triage entry was created. |
| **Triage Issue Type** | Groups triaged tests by issue type (Defect, Automation Issue, or custom types). |
| **Assignee** | Groups failing tests by their assignee. Unassigned tests go in a group at the end. |

Groups are sorted by member count (largest first). Expand or collapse each group with the accordion. The Summary view has its own **Group by** (Lane, Component, Team, Tag, Assignment, Path, None).

### Display Settings

The Display Settings popover controls how the test list looks:

| Setting | Options |
|---|---|
| **History** | Icons (default; a row of past run statuses), Bar (compact pass-rate bar above the test name), None (hidden). When not None, **Past runs shown** lets you pick 5, 10, 15 or 20 (default 5). |
| **Sort** | Name A-Z (default), Name Z-A, Last Executed, First Executed |
| **Columns** | Toggle: Full Test Name, Start Time, Browser, Device, Product Lane Indicator, Speed Indicator, Relations, Test Actions |

### Header Action Buttons

The buttons at the top right of the launch header show only an icon; hover for the name.

| Button (tooltip) | Description |
|---|---|
| **Refresh Test Cache** | Rebuilds the server-side test cache for the builds on screen (up to 50) and reloads the page. Admin only: other roles get a permission error. |
| **Notification Rules** | Configure email [notifications](./notifications.md) for this lane. Disabled unless your licence includes notifications. |
| **Quarantine Rules** | Manage the automatic [quarantine](./quarantine.md) rules that hide known-flaky tests. |
| **Auto Triage** | Open the [Auto-Triage](./auto-triage.md) panel to preview and apply triage matches. |
| **Copy AI prompt** (wand icon) | Builds a structured prompt of the currently filtered FAIL and RERUN_FAIL tests, grouped by error message, to paste into any AI chat. Disabled when there are no failing tests. |
| **Export options** | Menu with **Export as CSV**, **Latest Build Report (PDF)**, **Build History Report (PDF)**, **Copy for Slack** and **Copy for Teams**. All entries need a licence that includes export. See [Launches Report](#launches-report) and [CSV Export](#csv-export). |
| **Preferences** | Per-user preferences: **Default Status** (statuses selected on load) and **Saved Filters**. |
| **Help & Tour** | A guided page tour and a legend of the icons. |

The header also has a **Builds History** button (switch to an earlier build of the lane) and the **Compare** toggle (see [Comparison](#comparison)).

---

## Summary View

The **Summary** view answers "what needs a human right now?" for every loaded lane at once. It ignores the status filter and lists the failures that other filters would hide, so the numbers match the Slack and Teams texts.

At the top are chips for the whole selection: pass rate with its change from the previous run, failing count, and:

| Chip | Meaning |
|---|---|
| **need attention** | Failing with no owner, no triage, no quarantine and no active heal |
| **new** | Failing now, passed in the previous run |
| **still failing** | Also failed in the previous run |
| **chronic** | Failing for 10 or more runs |
| **flaky** | Pass and fail alternate across recent runs |
| **stale** | Assigned or triaged, yet failing for 5 or more runs |
| **missing / added** | Ran in the previous run but not this one, or the reverse |
| **quarantined** | Parked on purpose; not counted as failing |

Owner chips show who holds how many failures. Use **Group by** (Lane, Component, Team, Tag, Assignment, Path, None; a grouping appears only when some failing test has a value for it). Inside a group, failures that share an error message are clustered, so one root cause is one line. **Copy as text** copies the same summary as plain text.

**Example:** `nightly-regression` has 42 failures but 3 clusters. The top cluster, `Timeout waiting for #pay-button` (31 tests), is the one to triage first; triaging it once covers the other 30 when you tick **similar tests** in the Triage dialog.

---

## Bulk Actions

Click the **Select** button (checklist icon, List and Summary views only) to enter selection mode. Only failing tests can be ticked. A bar appears at the bottom with:

- **Assign (N)** — see [Assignment](./assignment.md#bulk-assignment)
- **Triage (N)** — admin and operator only. Opens **Triage Tests** where you pick one issue type and one tracking ticket for all selected tests. Passed tests, tests that are already triaged and tests with no failure message are skipped (the button shows how many qualify).
- **Unassign (N)** — shown when some selected tests are assigned
- **Clear**

At most 50 tests are sent per request.

---

## Test Detail Panel

Click any test row to open the detail panel. The page switches to a split-view layout: the test list shrinks to the left and the detail panel opens on the right. Drag the divider to resize. Click × (top-right) to close.

The panel header repeats the test's history and status, the tracking-ticket link (when triaged), and, when you have a run configuration, a **Quick Run** terminal button that copies a ready-to-run command.

### Action Menu

The ⋮ button in the panel header opens a context menu (also opened by clicking the status icon, or by right-clicking a test row in the list). Available actions depend on the test's status and your role. Viewers see only Pin.

| Action | Who and when | Description |
|---|---|---|
| **Set as pass manually** | Admin or operator, failing test | Overrides the status of a failing test to a rerun pass. A rerun-pass test shows **Set back to old status** to undo it. |
| **Triage (Link as Investigated)** | Admin or operator, failing test | Opens the Triage dialog. The sub-menu lists the lane's issue types. |
| **Link as Outage** | Admin or operator, failing test | Links the test to an outage. See [Link as Outage](#link-as-outage). |
| **Link as Custom State** | Admin or operator, failing test | Only appears when the lane has custom states. |
| **Remove Triage / Remove Outage** | Any triaged test | Clears the existing triage or outage entry. |
| **Assign Test / Unassign Test** | Admin or operator. Assign appears on failing tests only | Opens a dialog to assign to yourself or another user. See [Assignment](./assignment.md). |
| **Snooze Quarantine** | Admin or operator, quarantined test | Resolves the quarantine. If the test keeps failing, the rule can quarantine it again. |
| **Exempt from Quarantine** | Admin or operator, quarantined test | Excludes the test from all quarantine rules. See [Resolve vs Exempt](./quarantine.md#resolve-vs-exempt). |
| **Pin Test / Unpin Test** | Everyone | Pins the test for you personally. |

### Panel Tabs

Up to seven tabs are available, some conditional:

| Tab | When visible | Contents |
|---|---|---|
| **Comparison** | Only when Compare Mode is active | Side-by-side lane status cards and step comparison |
| **Overview** | Always | Triage info, error message, stack trace, AI analysis, test metadata, basic timing |
| **Steps** | Always | Structured steps — Setup, Body, Teardown — with search and rerun comparison |
| **Run** | Always | A command to re-run this specific test locally, built from the framework presets an admin configures in **Settings → General → Run Frameworks** |
| **Analytics** | Always | Full run history (last 6 months) with pass-rate stats and duration trend chart |
| **Triage History** | Only when the test has been triaged before | Table of past triage entries: tracking ticket, caused-by, when, and the failure message |
| **Auto Heal** | Only when an agent is connected, or the test has heal signals | Signal history of [auto-heal](./auto-heal.md) for this test |

### Overview Tab

From top to bottom:

1. **Triage Banner** (if triaged) — "Triaged test", issue-type badge, who triaged it and when, tracking-ticket link. If the triage was copied by [auto-triage](./auto-triage.md), the banner shows **Auto-triaged**, the match strategy (token / exact / stack), the source test, and either "Expires in N day(s)" or "Promoted" (no review period), with **Promote** (skip the review period) and **Undo** buttons. It also shows impact counts: how many other tests matched this triage this week and in total, with a list.
2. **Assignment Banner** (if assigned) — "Assigned to *user* since *date* by *assigner*".
3. **Auto-heal exclusion banner** (if an [exclusion rule](./auto-heal.md#exclusion-rules) covers the test) — the rule, lanes and reason.
4. **Quarantine Banner** (if quarantined) — rule name, what triggered it, start date and the failure ratio (failed builds / builds in the window). When the test has been quarantined more than once, a history of cycles can be expanded.
5. **Actions bar** — **AI** (Analyze with AI, Copy prompt) and **Agent** buttons (Auto rerun, Auto heal, Exclude from auto-heal) when they apply to you. See the notes below.
6. **Error Information** (failing tests only):
   - Error Message with copy button
   - Stack Trace Preview (first 200 characters) with copy button
   - AI Root Cause Analysis — shows the root-cause category, flakiness signal, confidence %, What Failed, Why and Suggested Fix, and whether the answer is cached or was applied to sibling tests
7. **Full Stack Trace** — scrollable, with copy button.
8. **Test Metadata** — Lane, environment badges (browser, device, platform, stage, version) and **Quick Information** (custom key/value fields from the reporter, each with a copy button; URLs become links).
9. **Basic Information** — Start Time, End Time, Duration, Description (if any), Path, File.
10. **Build Configuration** — shown when the build carries configuration data.

**AI buttons.** *Analyze with AI* and *Copy prompt* appear only when an AI provider is configured and you are an admin or operator on a licence that includes auto-triage. *Copy prompt* copies the structured prompt to paste into any AI chat. See [AI Analysis](./ai-analysis.md).

**Agent buttons.** *Auto rerun* reruns the test on your own [agent](./ureport-agent.md) and shows the result and output next to the original failure. *Auto heal* triggers [auto-heal](./auto-heal.md). *Exclude from auto-heal* stops auto-heal opening signals for this test.

### Steps Tab

Three sections: **Setup Steps**, **Body Steps**, **Teardown Steps**.

Additional controls:
- **Rerun Selector** — if the test has reruns, select one to compare steps side-by-side with the original run
- **Step Search** — filter steps by name in real time
- **Jump to First Failed Step** — scrolls directly to the first failing step
- **Original Failure Toggle** — for tests that passed after a rerun, toggle between final passing steps and original failing steps

#### Rich HTML Step Content

Step `detail` fields support a subset of HTML for richer output. Scripts, links, and event handlers are stripped for security. Allowed elements: `div`, `span`, `br`, `pre`, `code`, `b`, `i`, `strong`, `em`, `p`, `ul`, `ol`, `li`, `table`, `tr`, `td`, `th`, `thead`, `tbody`. Allowed attributes: `style`, `class`.

**Expandable payload block**

Use the `payload-toggle` class to add a click-to-expand section. The element immediately following the trigger is toggled on each click.

```html
<div class="payload-toggle" style="cursor:pointer">▶ Payload (click to expand)</div>
<pre style="display:none">
{
  "status": 200,
  "body": { "id": 42, "name": "example" }
}
</pre>
```

- The `<div class="payload-toggle">` is the clickable trigger.
- The **immediately following sibling element** (here `<pre>`) is shown/hidden on click.
- Use `<pre>` for formatted text. `<xmp>` is also accepted and is automatically converted to `<pre>`.

### Analytics Tab

- **Run History (last 6 months)** — Stat chips for 2 Weeks, 1 Month, 3 Months, and Overall showing run count and pass rate. Scrollable table of each individual run with date, status, and error message. Runs are grouped by product lane — active lane first, other lanes follow.
- **Duration History** — Min / Avg / Max / total Runs stat chips, plus a line chart of test duration over time.

---

## Triage

Triage (also called "Link as Investigated") associates a failing test with a known issue: why it fails and which ticket owns it. Once triaged, a test shows a triage badge in the test list and Overview tab. A triage entry applies to later failures that match it (same failure message, or token and stack trace, depending on the strategy below), so you triage once per root cause. A triaged test is still not counted as passed. Triage closes the test's open [assignment](./assignment.md#closed-by-triage) for the same failure, and [auto-triage](./auto-triage.md) can copy it to other tests.

**Example:** 31 tests fail with `Timeout waiting for #pay-button`. Triage one as *Defect* with ticket `CHK-482`, tick the similar tests in the dialog, and all 31 carry the badge. Tomorrow's failures with the same message are matched automatically.

### How to Triage

1. Click ⋮ on the test row or in the detail panel header (admin or operator only)
2. Select **Triage (Link as Investigated)** → expand sub-menu → choose issue type (Defect, Automation Issue, or a custom type). The Triage dialog opens.
3. Enter the **Tracking Ticket** (required): a ticket id such as `ABC-1234`, `#123` or `org/repo#123`, up to 50 characters. URLs and spaces are rejected. If an issue tracker is integrated, it offers autocomplete.
4. **Compare By Strategy** (shown only when an admin turned on **Settings → General → Advanced Analysis → Allow Compare By Selection**; the preselected value is the *Default Compare By Strategy* there):
   - **Failure Message** — matches tests whose failure message is identical. Use for deterministic assertion failures with consistent wording.
   - **Token & Stack Trace** — matches the same template of error at the same code location, ignoring dynamic values such as ids. More precise; use when the same failure can have varied error text.
5. Review the **similar tests** list ("Tests with the same failure message"): other failing tests in the current build with the same error. Tick the ones to triage together (**Select all** / **Deselect all**).
6. Optionally enable **Similarity Matching** (shown when the test has history) to also apply this triage to earlier runs. A slider (60–100%) sets the minimum message similarity, and a preview lists the affected history tests with their match score.
7. Click **Link test** to save.

### Default Issue Types

| Issue Type | When to use |
|---|---|
| **Defect** | A product bug caused the failure — a real regression in the application. |
| **Automation Issue** | The test itself is broken (selector, timing, test-code bug), not the product. |

Admins add or remove global issue types in **Settings → Issue types** (each has a key, label, icon and colour), and each lane picks which ones it offers under **Settings → Product lanes → lane → Issue Types**. See [Issue Types](./administration.md#issue-types). Custom types appear alongside these defaults in the Triage sub-menu.

### Remove Triage

Open the context menu → **Remove Triage** (or **Remove Outage** if linked as outage). The badge and matching propagation are removed immediately.

---

## Link as Outage

An **outage** represents a broader infrastructure or environment incident — a flaky environment, downstream dependency failure, or deployment issue — that caused many tests to fail simultaneously.

Triage = the test failed because of a specific code defect or automation issue.
Outage = the test failed because of an environmental or systemic problem unrelated to the test itself.

**Example:** at 02:10 the staging database is down and 120 tests fail with `connection refused`. Link one as an outage and all 120 in that run share one outage entry; the next night's run is untouched.

**Scope:** an outage applies to **one run only**, and is matched on the **exact error message**. The dialog says so: *"All tests with this exact error message will be linked as outage for the current run. No history runs will be affected."* Earlier runs and later builds are not touched. There is no time window, and nothing is detected automatically — an operator or admin links it by hand. To take one test out of an outage, use **Remove Outage** on that test.

Outage tests are shown with their own **Outage** status and count, separate from Triaged, but they are **not removed from the pass rate** (pass ÷ total), and they stay in the Launches list.

Outage entries display differently in dashboards: the Triaged Pie Chart and Summary Card — Triaged widget distinguishes outage failures from standard triaged failures.

**How to link:** ⋮ context menu → **Link as Outage** → choose issue type. Same Triage dialog opens, but the header reads "Link Test as Outage".

---

## Custom States

Custom states are admin-configured labels for failures that don't fit Defect or Automation Issue, such as "Blocked by dependency" or "Won't fix". Use one when the right answer is a status rather than a cause.

They are configured per lane in **Settings → Product lanes →** the lane **→ Investigated Settings → Custom States → Add custom state** (see [Custom States](./administration.md#custom-states)). Each state has a label, a key (auto-generated from the label), a colour and a **Time to Live (days)** (1 to 365, default 15). A custom state stops applying once its TTL has passed since the test was linked, so a "Blocked by dependency" label does not outlive the block.

The **Link as Custom State** option appears in the context menu only when the lane has at least one custom state. The test shows the custom-state badge with the configured colour instead of a standard issue-type badge.

---

## Assign Tests

Assign a failing test to a team member so everyone knows who is looking at it. The full guide, with bulk assignment, reminders and the Assignments page, is in [Assignment](./assignment.md).

1. ⋮ context menu → **Assign Test** (admin or operator, failing tests only)
2. Click **Assign to Me**, or search a username and click **Assign**
3. The test immediately shows an "Assigned to *user*" banner in the Overview tab and a user icon in the list

To unassign: context menu → **Unassign Test**. Use **Filters → Assigned To** or **Group By → Assignee** to see who holds what.

---

## Test Relations

Relations are custom metadata attributes attached to tests: component, team, tag, or any custom dimension your reporter sends. They are used to filter and group tests and to power the Treemap, Heatmap, and Relations Group By [dashboard](./dashboards.md) widgets. The **Tests → Relations** page lists them. Which relation filters a lane offers is set in **Settings → Product lanes → Relations Filter Settings**.

**Filter by relation:** in the Launches toolbar, the **Relations** button appears next to the search box when relation attributes are available. Each attribute shows a multi-select dropdown. Active relation filters appear as a tag in the info bar.

**Group by relation:** the **Summary** view's **Group by** offers Component, Team, Tag and any custom relation. List view's Group By covers failure message, triage fields and assignee (see above).

**Example:** filter `team = payments` to see only the failures the payments team owns, then assign them in bulk.

---

## Behavior Analysis

Behavior analysis automatically categorises every test in the current build based on its recent run history. The results appear as clickable insight badges in the toolbar info bar. Clicking a badge filters the test list to that category.

The analysis compares each test's current result with its results in the lane's previous builds (the builds in the history). SKIP and other non-decisive statuses are ignored. RERUN_PASS counts as a pass, and RERUN_FAIL and triaged statuses count as a fail. Quarantined tests are left out when they are hidden (the default). A test with no usable history is a New Test.

| Category | Logic |
|---|---|
| **New Failures** | Currently failing AND all previous runs passed. Highest-priority — likely genuine regressions. |
| **Consistently Failing** | Currently failing AND all previous runs also failed. Broken for multiple builds in a row. |
| **Intermittent Tests** | Mixed history (some passes, some failures) and failing now — or was failing with mixed history and passing now. Classic flaky test signature. |
| **Recently Fixed** | Currently passing AND all previous runs failed. A recent fix resolved the issue. |
| **Stable Tests** | Currently passing AND all previous runs also passed. No action needed. |
| **New Tests** | No history found — first appeared in this build or UID is new. |

---

## Performance

Each test's speed is categorised based on duration. UReport applies different thresholds depending on test type:

| Category | UI Tests (browser) | API / Other Tests |
|---|---|---|
| **Fast** | < 30 s | < 1 s |
| **Medium** | 30 s – 60 s | 1 s – 3 s |
| **Slow** | 60 s – 120 s | 3 s – 5 s |
| **Very Slow** | > 120 s | > 5 s |

The test type is the lane's `type` (for example `PLAYWRIGHT_UI` or `API_REGRESSION`). A type containing "UI", "WEB" or "BROWSER" uses the UI thresholds; one containing "API", "REST" or "SERVICE" uses the API thresholds. Everything else, and tests with no type, use the API thresholds. A test with no duration is shown as N/A. A test is Fast below the first threshold and Very Slow above the last; the boundary values fall in the lower category.

Filter by speed: **Filters panel → Execution Speed**. The panel shows average and total duration for the matched tests, and the **Speed Indicator** column (Display Settings) puts a bolt icon on each row. For trends over time see [Insights](./insights.md).

---

## Comparison

### Compare Mode

Compare Mode loads results from multiple product lanes simultaneously for side-by-side comparison. Ideal for cross-browser, cross-environment, or cross-team comparisons.

Toggle **Compare** with the switch in the launch header. When on, click the lane count button next to the toggle to manage the comparison lanes (the menu has **Add More Lanes** and **Clear All**).

**To add comparison lanes:**
1. Enable Compare
2. Click the lane count button
3. Choose **Add More Lanes** and pick lanes in the product-lane selector (a saved [preset](./administration.md#presets) applies several at once)
4. UReport loads test results from all selected lanes

**Example:** compare `checkout-service / chrome` with `checkout-service / firefox` to find the tests that fail only in Firefox.

### Comparison Tab in Detail Panel

When Compare Mode is active, a **Comparison** tab appears as the first tab:

- **Lane Overview** — A card for each comparison lane (labelled A, B, C, etc.) showing the test's status, environment badges, duration, and error snippet (if failing). If a test did not run in a lane, that card shows "NOT_RUN".
- **Step Comparison** — Select a lane with the letter buttons. Steps are displayed side-by-side: Base (left) vs Comparison (right) for each section (Setup, Body, Teardown).

### Rerun Step Comparison

When a test has reruns, the **Steps** tab shows a rerun selector dropdown. Select a rerun to display steps side-by-side: Original Run (left) vs Comparison (right). This is separate from cross-lane Compare Mode.

---

## Pinning

Pinning marks a test as important to you personally. Pins are stored per user and per test UID — they persist even when navigating to a different build.

- **Pin:** ⋮ context menu → **Pin Test** (available to every role)
- **Unpin:** ⋮ context menu → **Unpin Test**
- **View pinned only:** Filters panel → enable **Show Pinned Only**

---

## Launches Report

The **Export options** button in the header (file-export icon) generates a PDF or text summary of the current build state across all loaded lanes. Every entry in the menu needs a licence that includes export; without one the entries are disabled and the menu says "Upgrade License to unlock exports".

**Example:** before the morning stand-up, open `nightly-regression` with all lanes loaded, choose **Copy for Slack**, and paste the result into the team channel.

### Report Types

| Report | Format | Description |
|---|---|---|
| **Latest Build Report** | PDF (A4 landscape) | Snapshot of the current build — gatekeeping summary, no-action list, per-lane failing and triaged tests |
| **Build History Report** | PDF (A4 landscape) | Trend analysis across all loaded builds — average pass rate, best/worst build, improving/declining/stable trend, top recurring failures |
| **Copy for Slack** | Text (copy to clipboard) | Stand-up summary in Slack formatting: overall pass rate, one line per lane with failures (pass rate, change, failing / new / needs attention, link to the launch), what needs a human today, new failures and who owns the rest |
| **Copy for Teams** | Text (copy to clipboard) | The same summary in Microsoft Teams markdown, with the lane names as links |

Both texts, and the **Copy as text** button of the Summary view, come from one builder, so the numbers always match the Summary view. A test that needs a human is a failing test with no owner, no known issue, no quarantine and no active Auto-Heal. Quarantined tests are counted on their own and are not part of the failing numbers. Long lists are cut (8 lanes, 8 groups, 3 test names each) to keep the message short.

### Latest Build Report Contents

1. **Gatekeeping Summary** — Table of all lanes with pass rate (colour-coded green/amber/red), total/pass/fail/KI/assigned/no-action counts, plus a combined row
2. **No Action Taken** — List of failing tests that are neither assigned nor triaged (highlighted red). If all failing tests are covered, shows a green confirmation instead.
3. **Per-Lane Detail** (one page per lane) — Latest build stats, failing tests with truncated error message and assignee, triaged tests with issue type / cause / ticket link / assignee

### Build History Report Contents

1. **History Summary** — Per-lane: build count, average test count, average pass rate, best/worst build, trend (Improving / Stable / Declining)
2. **Build History by Lane** — All loaded builds in chronological order with full status breakdown and colour-coded pass rate
3. **Top Recurring Failures** — Up to 20 tests ranked by fail count across all loaded builds, with last failed build and assignee

### No-Action Definition

A failing test is considered **No Action** when it is not investigated (not triaged/KI/outage) AND not assigned to a user, and it is not quarantined. These appear prominently in the report as they represent unowned failures. The Slack and Teams texts use a stricter test for "needs a human": no owner, no triage, no quarantine and no active auto-heal.

---

## CSV Export

Choose **Export options → Export as CSV** in the header. A dialog lets you pick the columns, then downloads `launches_<date>.csv`. The export respects the current filters and view: only tests shown on screen are included.

Columns you can choose: Test Name, Status, Failure, Start Time (selected by default), End Time, Duration, Tags, Components, Teams (off by default), and one column for each custom relation of the lane.

Requires a licence that includes export.

---

---

## Related pages

- [Life of a Failing Test](./failure-lifecycle.md) — how assignment, triage, quarantine and auto-heal fit together
- [Assignment](./assignment.md), [Quarantine](./quarantine.md), [Auto-Triage](./auto-triage.md), [Auto-Heal](./auto-heal.md)
- [Insights](./insights.md) — trends for flaky tests, speed, triage and assignment
- [AI Analysis](./ai-analysis.md) — the same data through the MCP server

Next: [Dashboards →](./dashboards.md)
