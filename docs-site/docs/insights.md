---
sidebar_position: 13
title: Insights
description: The Insights page in UReport shows how quarantine, triage, assignment, test speed, AI analysis and auto-heal are doing. What each number means, where it comes from, and what it cannot tell you.
---

# Insights

The Insights page answers one question per area: how is this workflow doing? It shows counts, rates, trends and the items that need attention, for a period you choose. It is at `/insights` and any signed-in user can open it.

Pick an area at the top, then a period (the default is **Week**), and optionally a product and a build type. The area, period and filters are kept in the address, so a view can be linked and the browser back button works.

Insights read data UReport already holds. Nothing is recorded just for this page, and the page never changes data.

**What problem it solves.** The other pages show one test or one launch at a time. Insights shows the whole workflow: is the [quarantine](./quarantine.md) list growing or shrinking, is [triage](./test-analysis.md#triage) keeping up, is assigned work getting stuck, are tests getting slower. For example, a team lead opens **Quarantine** on a Monday, sees *Net change +12* for the week and *Repeat offenders 5*, and knows the quarantine rules are letting flaky tests back in too early before anyone has complained.

:::tip[Start with the question]
Quarantine and Assignment for "is the backlog growing?", Speed for "are we getting slower?", Triage and AI accuracy for "is analysis keeping up?", Overlap for "are people working on the same tests twice?".
:::

---

## Areas

| Area | Question it answers | Has a period |
|---|---|---|
| [Quarantine](#quarantine) | How many tests are quarantined, how many came and went, and which tests are flaky and not yet handled? | Yes |
| [Triage](#triage) | How many failures were triaged, by whom, and how many by [auto-triage](./auto-triage.md)? | Yes |
| [Assignment](#assignment) | How much [assigned](./assignment.md) work is open, and how long has it waited? | Yes |
| [Speed](#speed) | How long do tests take, and which got slower? | Yes |
| [AI accuracy](#ai-accuracy) | How do the AI root causes compare with what people recorded? | Yes |
| [Auto Heal](#auto-heal) | What did [auto-heal](./auto-heal.md) do, and did reruns help? | Yes |
| [Overlap](#overlap) | Which tests are held by several workflows at once? | No, a snapshot of now |

Quarantine, Triage, Assignment, Speed and Overlap are in every licence. AI accuracy needs the `auto-triage` licence feature. Auto Heal needs the `auto-triage` feature and the auto-heal plugin; when either is missing the option is not shown (it is left out, not shown locked). Overlap is always the last option. If the address names an area you do not have, the page opens the first one.

---

## Toolbar and licence limits

- **Period:** Week (7 days, the default), 2 Weeks, Month (30 days), 3 Months (90 days) or Custom. A custom range runs from the start of the first day to the end of the last, and you must pick both days before anything loads.
- **All products / All types:** narrow everything on the page except the "by lane" table, which always lists every lane so you can compare them. Click a lane row in that table to narrow the page to it.
- **Group by:** on Quarantine, Triage and Assignment you can choose *No grouping*, *By team* or *By component* (see [By team or component](#by-team-or-component)).
- **Export CSV:** downloads the "By lane" table of the current view (`insights-<area>-<period>.csv`). It needs the `export` licence feature.
- **Refresh:** the circular arrow reloads the view.

| Licence | What you get |
|---|---|
| Community | Periods up to 31 days (Week, 2 Weeks, Month). 3 Months and Custom are shown disabled with a lock and a "Team plan" hint. A link that asks for one of them opens on Month instead. |
| Team and above | 3 Months, custom ranges, CSV export. |

The period limit is enforced by the server as well as by the page, so calling the API or an MCP tool with a longer period on a community licence answers an error ("Periods longer than 31 days need a Team plan or above"). The server cannot tell a custom range from a preset, so a short custom range is accepted; it reads no more data than the month preset.


## When the numbers are partial

Insights never stops silently. When an answer covers only part of the data, it says so:

| Why | What you see | Fix |
|---|---|---|
| **Sampled builds** (Speed and flaky) | `sampled: true`, and a note "Based on a sample: X of Y builds (up to 3 per lane per day)" | **Load all builds** (or `exact=true`) |
| **More than 20,000 builds** in the period (Speed and flaky) | `truncated: true`, and a note that the numbers cover only part of the period | Narrow the period or the lane. Loading all builds does not help. |
| **More than 50,000 records** of one kind (Quarantine, Triage, Assignment, Overlap and AI accuracy read at most 50,000 each) | `truncated: true`, and a note that the numbers cover only part of the data | A shorter period helps only the reads that filter by date: the stays that ended (Quarantine) and AI accuracy. Triage, Assignment and Overlap read every record whatever the period, product or type (those are applied after the read, and the by-lane table needs every lane), so nothing on the page helps there. |

`truncated` is always present: `false` when nothing was left out. The same field is in the API and in the `get_insights_*` MCP tools, so a script or an AI client can check it before trusting a number. Past the record limit the page reads the newest 50,000 records (by when each was created), so the oldest are the ones left out. Treat the counts as a lower bound: totals such as "on record now" and "open now" are still short.

---

## Quarantine

Source: the quarantine records and their history (see [Quarantine](./quarantine.md)). Unlike triage and assignment, quarantine keeps history, so everything here has a real time axis.

**Example.** Period = Week. *Quarantined 14*, *Resolved 9*, *Net change +5*: five more tests are in quarantine than a week ago. *Rule effectiveness* shows rule "3 fails in 5 builds" released 8 stays and 4 of them came back, so its auto-resolve setting is probably too eager (see [Auto-Resolve](./quarantine.md#auto-resolve)).

| Number | Meaning |
|---|---|
| Total quarantine | Tests in quarantine now, whatever the period. |
| Quarantined | Stays that started in the period. |
| Resolved | Stays that ended in the period. |
| Net change | Quarantined minus resolved. Above zero the quarantine is growing. |
| Repeat offenders | In quarantine now and quarantined before. |
| Median stay | How long the stays that ended in the period lasted. |
| Exempt | Tests taken out of quarantine for good. |

Other blocks on the view:

- **How stays ended:** automatically (the test passed enough builds in a row, so the rule released it), by hand (someone released it from the Quarantine page), or exempted (taken out and marked so it is never quarantined again).
- **How long a stay lasts:** median and 90th percentile, for stays that ended ("Stays that ended") and, separately, for stays still going ("Stays in progress").
- **Trend:** tests quarantined and resolved, per day or week.
- **By rule:** the rules that quarantined most.
- **Rule effectiveness:** per rule, the stays it released in the period, how many of those came back (the same test was quarantined again later), the automatic share and the median stay. A test released only just now has had no time to come back, so the return rate reads low for a short or recent period.
- **In quarantine longest** and **Repeat offenders:** lists to act on, each row linking to the test on the Quarantine page.
- **By lane:** every product and type to compare (In quarantine, Quarantined, Resolved, Repeat, Median stay).

### Flaky candidates

The Quarantine view also lists tests that keep switching between pass and fail and are not quarantined yet, so you can see flakiness nobody has handled. It is titled **Flaky, not yet handled**. The same list is available as the `get_insights_flaky` MCP tool.

**Example.** `checkout > apply coupon` ran 12 times this week with the results P P F P F F P P F P P F: 7 flips and a 42% fail rate. It is a flaky candidate. A test that failed 12 of 12 runs is not listed (it is broken, not flaky), and one that failed once in 12 runs has only 1 flip, so it is not listed either.

A test is a flaky candidate when, in the period, it has:

- at least **5 runs**,
- at least **2 flips**, where a flip is a change between pass and fail from one run to the next (runs ordered by their build's start time),
- at least one failure, and a fail rate **under 90%**, so a test that simply always fails is not listed.

A passing rerun (`RERUN_PASS`) counts as a pass; the individual rerun attempts are not counted as runs. Tests already in quarantine are still returned, flagged `quarantined`, and the page lists the ones that are not quarantined first. Tests are told apart by product, type and uid. The list holds the 50 tests with the most flips; the page also says how many tests had enough runs to be considered.

A flaky candidate is a count of pass/fail changes. It does not say why the test flips.

**Recovered by retry.** The flip count uses the first attempt of each test in a build. A test that fails its first attempt and passes on a retry leaves the build green, so the counts above show only a fail. UReport also counts those builds: each candidate has `retryRecovered`, the number of builds where the test failed first and passed on a retry. Tests with **2 or more** such builds that are not flaky candidates are listed apart as `recoveredByRetry` (with `recoveredCount`), for example a test that fails its first attempt in every build and always passes on retry. It is not a candidate (it never flips), but it is still flaky. A retry is a rerun result of the build; overriding a result to pass by hand is not a retry. Only reporters that send every attempt give counts (the Playwright, TestNG, Mocha, pytest and Jest reporters do; Jest's failed attempts are rebuilt from its attempt count, so they carry no time or error unless Jest logs it). The same sample applies as for the rest of the list. This does not change CI or the build result.

**Sampled by default.** To stay fast on a large history, the flaky list and the Speed view are computed from up to **3 builds per lane per day**, spread evenly over the day, not from every build. The counts (runs, flips, tests considered, runs and tests measured) then describe that sample, and a flip between builds that were not sampled can be missed. The response says `sampled`, and how many builds were found (`buildsInPeriod`) and read (`buildsRead`). On the page a note says "Based on a sample: X of Y builds (up to 3 per lane per day)" and offers a **Load all builds** button. Click it to read every build; on a large installation that can take a minute or more. The same switch is the `exact=true` query parameter, or `exact` on the MCP tools. If a period has more than 20,000 builds, the page says the numbers cover only part of it.

---

## Triage

Source: the investigated tests, that is, the failures people (or [auto-triage](./auto-triage.md)) have triaged (see [Test Analysis](./test-analysis.md#triage) and [Life of a Failing Test](./failure-lifecycle.md)).

**Example.** *Triaged 40, Auto-triaged 65%, With a ticket 30%*: of 40 triages created this week, 26 were made by auto-triage and only 12 link a ticket. The **Auto-triages about to expire** list shows which provisional ones stop applying soonest, so you can promote the good ones before they lapse.

A triage has a creation date and no end date. No moment is recorded when a triage stops mattering, and none will be added. So this area is a **snapshot plus a creation count**. It never shows a time to triage or a time to resolve.

| Number | Meaning |
|---|---|
| Triaged | Triages created in the period. |
| On record | Triages in the database now, whenever they were created. Expired auto-triages stay on record. |
| Auto-triaged | Share of the triages created in the period that were made automatically. |
| With a ticket | Share of the triages created in the period that have a ticket linked. |
| Provisional | Auto-triages that will expire and have not yet. |
| Expired | Auto-triages past their TTL. |

Expired and provisional are approximate: the expiry is worked out as creation date plus TTL, while the real check counts from the test's run time. Other blocks: **How they were made** (by hand, *Auto: token* which has no review period, *Auto: same message* and *Auto: same stack* which expire after their TTL, see [TTL by match type](./auto-triage.md#ttl-by-match-type)), **Caused by** (the most used causes, top 10), **Triaged by** (people who triaged by hand, top 10), a trend of manual against auto, a by-lane table, and **Auto-triages about to expire**, a worklist for promoting the good ones (see [Promoting a Match](./auto-triage.md#promoting-a-match)).

---

## Assignment

Source: the assignments (see [Assignment](./assignment.md) and [what closes an assignment](./failure-lifecycle.md#what-closes-an-assignment)).

**Example.** *Open now 23, Open over a week 6, Oldest open 19 days*: six failures were handed to someone more than a week ago and nothing has happened. **Open work by person** shows one person holds 11 of the 23, which is the conversation to have.

An assignment has the day it was made and a state, but no date for when it was closed. So this area counts what was assigned in the period, what is open now and how long it has waited. It **never shows a time to resolve**.

| Number | Meaning |
|---|---|
| Open now | Open assignments now, whenever they were made. |
| Assigned | Assignments made in the period. |
| Resolved | Of the assignments made in the period, how many were resolved when the test was triaged. |
| Unassigned | Of those, how many were taken off the person. |
| Open over a week | Open assignments that have waited more than 7 days. |
| Oldest open | How long the longest-waiting open assignment has waited. |
| People with open work | How many different people hold open assignments. |

Other blocks: **How long open work has waited** (under 3 days, 3 to 7 days, over 7 days), **Open work by person** (top 10), a trend of assignments made (coloured by their state today: open, resolved, unassigned), and **Open longest**, the open assignments waiting longest. "Waiting" is the time since the assignment was made, not the time to fix the test.

---

## Speed

Source: test results of builds that are not archived. A test has no duration field, so the duration of a run is its end time minus its start time. Runs with a missing time or a duration of 0 or less are ignored, as are reruns. Passed, failed and rerun-passed runs are measured. To keep the page fast on a large history, durations are counted in steps of 5% inside the database, so every duration, median, 90th percentile and ratio on this view is approximate, within about 5%. A run counts on the day and in the period in which the run itself started.

| Number | Meaning |
|---|---|
| Median run | Half of the measured runs took less than this. |
| 90th percentile | 9 in 10 runs took less than this. |
| Slower than before | Tests that got slower than in the period before (rule below). |
| Tests / runs measured | What the numbers are based on. |

**Fast, medium, slow.** Each test is placed by its median duration. A build type that names UI, WEB or BROWSER uses the UI limits; any other type, or none, uses the stricter API limits.

| Kind | Fast | Medium | Slow |
|---|---|---|---|
| API (and any other type) | under 1 s | up to 3 s | over 3 s |
| UI | under 30 s | up to 60 s | over 60 s |

**Slower than before.** The period before is as long as the chosen period and ends where it starts. A test is flagged when all of these hold:

- its median in this period is at least **1.5 times** its median in the period before,
- and at least **1 second** more,
- and it has at least **3 runs** in each period.

A test with fewer than 3 runs in either period is never flagged, so a new test cannot show as a regression. The list is sorted by ratio.

**Example.** Period = Month, API lanes. `GET /orders` had a median of 400 ms in the previous 30 days and 1.2 s now, with 20 runs in each: ratio 3.0 and 800 ms more is below the 1 s minimum, so it is **not** flagged, while `GET /reports` going from 1.0 s to 2.5 s is. Use the ratio and the minimum together to ignore noise on very fast tests.

Other blocks: a trend of median and 90th percentile per day or week, **Tests by speed**, **Slower than before**, **Slowest tests** (by median run) and a by-lane table. The comparison with the earlier period is made of medians, so one slow run does not flag a test.

---

## AI accuracy

Source: AI analyses (see [AI Analysis](./ai-analysis.md)) made in the period. Needs the `auto-triage` licence feature.

**Example.** The AI said *Environment Issue* for 30 tests. People later triaged 22 of them: 14 as "Environment Issue", 5 as "env flake", 3 as "Code Defect". The grid shows these as three cells; you decide that the first two agree (19 of 22) and the third does not.

The AI picks a root cause category from a fixed list. The human cause is **free text** that a person typed when triaging. "Environment Issue" and "env flake" mean the same to a person and are different strings to a program. So the page shows a **grid** of AI category against human cause and deliberately shows **no match percentage or accuracy score**. Read the grid and judge which pairs mean the same.

| Number | Meaning |
|---|---|
| AI analyses | Analyses the AI made in the period. |
| With a human cause | Analyses whose test someone has since triaged and named a cause for. |
| Without a human cause | Analyses nobody has compared with a person's cause yet. |
| Categories used by the AI | How many different categories the AI used. |

The human cause is recorded when a person saves a triage for a test that already has an AI analysis (see [Human feedback](./ai-analysis.md#human-feedback-loop)). Tests triaged before the AI analysis was run do not count.

The grid shows the 10 most common categories and the 10 most common human causes; the rest are folded into "(other)". An analysis with no category is "(none)". Human causes are grouped without regard to case or surrounding spaces. Only analyses with a human cause appear in the grid cells; the per-category totals show how many analyses had none.

---

## Auto Heal

Source: heal signals and reruns from the auto-heal plugin (see [Auto Heal](./auto-heal.md) and the [agent](./ureport-agent.md) that runs them). It has two views, **Heal signals** and **Reruns**. Reruns are the signed-in user's own reruns. The Auto Heal page keeps a weekly strip with a "View insights" link to this area; clicking an outcome opens the Auto Heal page filtered to it. Auto Heal keeps its own endpoints in the plugin, and the MCP covers it with the `get_heal_*` tools (see [MCP tools](#mcp-tools)).

---

## Overlap

Source: active quarantines, open assignments and triages in effect, read now. Overlap is a **snapshot of now**, so there is no period and no community limit.

A test is told apart by product, type and uid. A test held by several workflows at once may be duplicated work or forgotten work. The view shows the seven combinations as bars (*Quarantine only*, *Assignment only*, *Triage only*, the three pairs, and *All three*), a by-lane table, and a **Most attention** list of the tests held by two or more areas, most areas first and then longest in quarantine.

**Example.** A test that is quarantined, assigned to Sam and carries a manual triage is in *All three*: three people may have each handled it separately, and nobody closed it. Clearing the assignment (the triage already answers the question) is usually the fix. An auto-triage past its TTL does not count as holding the test.

Heal attempts are not part of overlap: heal signals belong to the auto-heal plugin, which the core application does not read.

---

## By team or component

On Quarantine, Triage and Assignment, **Group by** splits the numbers by team or component (the choice is kept in the address as `group_by`). The groups come from the test relations (the `teams` and `components` fields the reporters send). The table shows the 15 largest groups, with a "current" count (in quarantine now, on record, open now) and an "in period" count (entered, triaged, assigned).

- A test with several teams or components counts under each of them, so the group counts can add up to more than the total.
- A test without a value is under `(none)`.
- The grouping is only as good as the relations your reporters send.

**Example.** Group by *team*: `payments` has 12 tests in quarantine now and 3 entered this week, `(none)` has 40. The 40 are tests whose reporter never sent a team, so fix the annotation first, then read the table.

---

## Click-through

List rows link to the page that holds the record, filtered to that test. Quarantine, Investigated tests and Assignments open filtered by `?uid=` (and the lane's product and type). Flaky candidates link to the Quarantine page when the test is in quarantine, otherwise to Launches opened on the test. The Speed lists link to Launches opened on the test.

Bars and tiles are not links.

---

## Dashboard widget

A [dashboard](./dashboards.md#insights) can hold an **Insights** widget (choose it in the *Add widget* dialog). It shows the headline numbers and, under them, the trend of one source for a week to three months, optionally for one product and type. Sources: Quarantine, Triage, Assignment, Speed, Overlap (numbers and bars only, it has no period), and, when auto-heal is available, *Auto Heal: heal signals* and *Auto Heal: reruns*. AI accuracy and the flaky list are not widget sources. It reads the same data as the page, so the two cannot disagree, and its "More" link opens the same view on the Insights page.

Periods are Week, 2 Weeks, Month and 3 Months (3 Months is disabled on a community licence). The viewer can change the period from the widget header; that choice is for that view only and is not saved.

The widget is not tied to a build lane. With no product or type of its own it follows the dashboard's lane, if the dashboard has one.

**It is not shown in a shared (public) dashboard.** A shared dashboard shows a notice instead and fetches nothing, because insight data includes people's names (assignees and triagers).

---

## API

All read-only, under `/api/insights`, signed in with a session or an [API token](./ai-analysis.md#connect-an-mcp-client):

| Endpoint | Area |
|---|---|
| `GET /quarantine` | Quarantine, with rule effectiveness |
| `GET /triage` | Triage |
| `GET /assignment` | Assignment |
| `GET /speed` | Speed |
| `GET /flaky` | Flaky candidates |
| `GET /ai-accuracy` | AI accuracy (needs `auto-triage`) |
| `GET /overlap` | Overlap (only `product` and `type`) |

Common query: `since` and `until` (ISO 8601; default the 7 days before now), `tz_offset`, `product`, `type`, and on quarantine, triage and assignment `group_by=team|component`. Speed and flaky also take `exact=true`. Auto Heal keeps its own endpoints in the plugin.

---

## MCP tools

The same numbers are available to AI assistants through the [MCP server](./ai-analysis.md#mcp-server). Example prompt: "How many tests entered quarantine last week compared with how many left, per team?" calls `get_insights_quarantine` with `group_by: team`. The tools call the same functions as the page, so they agree with it, and they are read-only.

| Tool | Area |
|---|---|
| `get_insights_quarantine` | Quarantine |
| `get_insights_triage` | Triage |
| `get_insights_assignment` | Assignment |
| `get_insights_speed` | Speed |
| `get_insights_flaky` | Flaky candidates |
| `get_insights_ai_accuracy` | AI accuracy |
| `get_insights_overlap` | Overlap |

Arguments, all optional:

| Argument | Meaning |
|---|---|
| `since`, `until` | The period, ISO 8601 (a date without an offset is UTC). Default: the 7 days before `until`, and `until` is now. |
| `tz_offset` | Viewer time zone in minutes as JavaScript `getTimezoneOffset` gives it (300 for New York in winter). Only the days of the series use it. Default 0. |
| `product`, `type` | Narrow everything except the by-lane rows. Exact names. |
| `exact` | `get_insights_speed` and `get_insights_flaky` only. `true` reads every build instead of the sample (see [Sampled by default](#flaky-candidates)). |
| `group_by` | `team` or `component`. Quarantine, triage and assignment only. Adds `byGroup`. |

`get_insights_overlap` takes only `product` and `type`. The licence rules apply: a community licence is limited to 31 days, and `get_insights_ai_accuracy` needs `auto-triage`.

---

## What Insights does not do

- No time to triage and no time to resolve. The data to compute them is not recorded.
- No single AI accuracy score.
- No weekly digest and no scheduled delivery. Insights are read on the page, through the API or through MCP.
- Heal attempts are not part of Overlap.
