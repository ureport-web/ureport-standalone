---
sidebar_position: 13
title: Insights
description: The Insights page in UReport shows how quarantine, triage, assignment, test speed, AI analysis and auto-heal are doing. What each number means, where it comes from, and what it cannot tell you.
---

# Insights

The Insights page answers one question per area: how is this workflow doing? It shows counts, rates, trends and the items that need attention, for a period you choose. It is at `/insights` and any signed-in user can open it.

Pick an area at the top, then a period, and optionally a product and a build type. The area, period and filters are kept in the address, so a view can be linked and the browser back button works.

Insights read data UReport already holds. Nothing is recorded just for this page, and the page never changes data.

---

## Areas

| Area | Question it answers | Has a period |
|---|---|---|
| [Quarantine](#quarantine) | How many tests are quarantined, how many came and went, and which tests are flaky and not yet handled? | Yes |
| [Triage](#triage) | How many failures were triaged, by whom, and how many by auto-triage? | Yes |
| [Assignment](#assignment) | How much work is open, and how long has it waited? | Yes |
| [Speed](#speed) | How long do tests take, and which got slower? | Yes |
| [AI accuracy](#ai-accuracy) | How do the AI root causes compare with what people recorded? | Yes |
| [Auto Heal](#auto-heal) | What did auto-heal do, and did reruns help? | Yes |
| [Overlap](#overlap) | Which tests are held by several workflows at once? | No, a snapshot of now |

Quarantine, Triage, Assignment, Speed and Overlap are in every licence. AI accuracy needs the `auto-triage` licence feature. Auto Heal needs the `auto-triage` feature and the auto-heal plugin; when either is missing the option is not shown.

---

## Toolbar and licence limits

- **Period:** week, 2 weeks, month, 3 months or a custom range.
- **Product and type:** narrow everything on the page except the "by lane" table, which always lists every lane so you can compare them.
- **Group by:** on Quarantine, Triage and Assignment you can split the numbers by team or component (see [By team or component](#by-team-or-component)).
- **Export CSV:** exports the "by lane" table of the current view. It needs the `export` licence feature.

| Licence | What you get |
|---|---|
| Community | Periods up to 31 days (week, 2 weeks, month). 3 months and Custom are shown disabled. |
| Team and above | 3 months, custom ranges, CSV export. |

The period limit is enforced by the server as well as by the page, so calling the API or an MCP tool with a longer period on a community licence answers an error ("Periods longer than 31 days need a Team plan or above"). The server cannot tell a custom range from a preset, so a short custom range is accepted; it reads no more data than the month preset.

---

## Quarantine

Source: the quarantine records and their history (see [Quarantine](./quarantine)). Unlike triage and assignment, quarantine keeps history, so everything here has a real time axis.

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

- **How stays ended:** automatically (the rule released it), by hand, or exempted.
- **Time in quarantine:** median and 90th percentile, for stays that ended and, separately, for stays still going.
- **By rule:** the rules that quarantined most.
- **Rule effectiveness:** per rule, the stays it released in the period, how many of those came back (the same test was quarantined again later), the automatic share and the median stay. A test released only just now has had no time to come back, so the return rate reads low for a short or recent period.
- **Longest stays** and **repeat offenders:** lists to act on.
- **By lane:** every product and type to compare.

### Flaky candidates

The Quarantine view also lists tests that keep switching between pass and fail and are not quarantined yet, so you can see flakiness nobody has handled. The same list is available as the `get_insights_flaky` MCP tool.

A test is a flaky candidate when, in the period, it has:

- at least **5 runs**,
- at least **2 flips**, where a flip is a change between pass and fail from one run to the next (runs ordered by their build's start time),
- at least one failure, and a fail rate **under 90%**, so a test that simply always fails is not listed.

A passing rerun (`RERUN_PASS`) counts as a pass; the individual rerun attempts are not counted as runs. Tests already in quarantine are still returned, flagged `quarantined`, and the page lists the ones that are not quarantined first. Tests are told apart by product, type and uid. The list holds the 50 tests with the most flips; the page also says how many tests had enough runs to be considered.

A flaky candidate is a count of pass/fail changes. It does not say why the test flips.

**Sampled by default.** To stay fast on a large history, the flaky list and the Speed view are computed from up to **3 builds per lane per day**, spread evenly over the day, not from every build. The counts (runs, flips, tests considered, runs and tests measured) then describe that sample, and a flip between builds that were not sampled can be missed. The response says `sampled`, and how many builds were found (`buildsInPeriod`) and read (`buildsRead`). Ask for `exact` (the `exact=true` query parameter, or `exact` on the MCP tools) to read every build; on a large installation that can take about a minute.

---

## Triage

Source: the investigated tests (see [Test Analysis](./test-analysis)).

A triage has a creation date and no end date. No moment is recorded when a triage stops mattering, and none will be added. So this area is a **snapshot plus a creation count**. It never shows a time to triage or a time to resolve.

| Number | Meaning |
|---|---|
| Triaged | Triages created in the period. |
| On record | Triages in the database now, whenever they were created. Expired auto-triages stay on record. |
| Auto-triaged | Share of the triages created in the period that were made automatically. |
| With a ticket | Share of the triages created in the period that have a ticket linked. |
| Provisional | Auto-triages that will expire and have not yet. |
| Expired | Auto-triages past their TTL. |

Expired and provisional are approximate: the expiry is worked out as creation date plus TTL, while the real check counts from the test's run time. Other blocks: how the triage was made (by hand, token, same message, same stack), the most used causes, people who triaged by hand (top 10), a trend of manual against auto, and a list of the provisional auto-triages that expire soonest, which is a worklist for promoting the good ones.

---

## Assignment

Source: the assignments (see [Assignment](./assignment)).

An assignment has the day it was made and a state, but no date for when it was closed. So this area counts what was assigned in the period, what is open now and how long it has waited. It **never shows a time to resolve**.

| Number | Meaning |
|---|---|
| Open now | Open assignments now, whenever they were made. |
| Assigned | Assignments made in the period. |
| Resolved | Of the assignments made in the period, how many were resolved when the test was triaged. |
| Unassigned | Of those, how many were taken off the person. |
| Open over a week | Open assignments that have waited more than 7 days. |
| Oldest open | How long the longest-waiting open assignment has waited. |

Other blocks: age of open work (under 3 days, 3 to 7 days, over 7 days), open workload per assignee (top 10), a trend of assignments made, and the open assignments waiting longest. "Waiting" is the time since the assignment was made, not the time to fix the test.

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

Other blocks: a trend of median and 90th percentile per day or week, the slowest tests, and a by-lane table. The comparison with the earlier period is made of medians, so one slow run does not flag a test.

---

## AI accuracy

Source: AI analyses (see [AI Analysis](./ai-analysis)) made in the period. Needs the `auto-triage` licence feature.

The AI picks a root cause category from a fixed list. The human cause is **free text** that a person typed when triaging. "Environment Issue" and "env flake" mean the same to a person and are different strings to a program. So the page shows a **grid** of AI category against human cause and deliberately shows **no match percentage or accuracy score**. Read the grid and judge which pairs mean the same.

| Number | Meaning |
|---|---|
| AI analyses | Analyses the AI made in the period. |
| With a human cause | Analyses whose test someone has since triaged and named a cause for. |

The grid shows the 10 most common categories and the 10 most common human causes; the rest are folded into "(other)". An analysis with no category is "(none)". Human causes are grouped without regard to case or surrounding spaces. Only analyses with a human cause appear in the grid cells; the per-category totals show how many analyses had none.

---

## Auto Heal

Source: heal signals and reruns from the auto-heal plugin (see [Auto Heal](./auto-heal)). It has two views, **Heal signals** and **Reruns**. Reruns are the signed-in user's own reruns. The Auto Heal page keeps a weekly strip with a "View insights" link to this area.

---

## Overlap

Source: active quarantines, open assignments and triages in effect, read now. Overlap is a **snapshot of now**, so there is no period and no community limit.

A test is told apart by product, type and uid. A test held by several workflows at once may be duplicated work or forgotten work. The view shows the seven combinations as bars, a by-lane table, and the tests held by two or more areas, most areas first and then longest in quarantine. An auto-triage past its TTL does not count as holding the test.

Heal attempts are not part of overlap: heal signals belong to the auto-heal plugin, which the core application does not read.

---

## By team or component

On Quarantine, Triage and Assignment, **Group by** splits the numbers by team or component. The groups come from the test relations (the `teams` and `components` fields the reporters send). The table shows the 15 largest groups, with a "current" count (in quarantine now, on record, open now) and an "in period" count (entered, triaged, assigned).

- A test with several teams or components counts under each of them, so the group counts can add up to more than the total.
- A test without a value is under `(none)`.
- The grouping is only as good as the relations your reporters send.

---

## Click-through

List rows link to the page that holds the record, filtered to that test. Quarantine, Investigated tests and Assignments open filtered by `?uid=`. Flaky candidates link to the Quarantine page when the test is in quarantine, otherwise to Launches searching for the test. The Speed lists link to Launches searching for the test.

Bars and tiles are not links.

---

## Dashboard widget

A dashboard can hold an **INSIGHTS** widget. It shows the headline numbers and, under them, the trend of one source (Quarantine, Triage, Assignment, Overlap, and Auto Heal signals or reruns when available) for a week to three months, optionally for one product and type. It reads the same data as the page, so the two cannot disagree, and its "More" link opens the same view on the Insights page.

The widget is not tied to a build lane. With no product or type of its own it follows the dashboard's lane, if the dashboard has one.

**It is not shown in a shared (public) dashboard.** A shared dashboard shows a notice instead and fetches nothing, because insight data includes people's names (assignees and triagers).

---

## API

All read-only, under `/api/insights`:

| Endpoint | Area |
|---|---|
| `GET /quarantine` | Quarantine, with rule effectiveness |
| `GET /triage` | Triage |
| `GET /assignment` | Assignment |
| `GET /speed` | Speed |
| `GET /flaky` | Flaky candidates |
| `GET /ai-accuracy` | AI accuracy (needs `auto-triage`) |
| `GET /overlap` | Overlap (only `product` and `type`) |

Common query: `since` and `until` (ISO 8601; default the 7 days before now), `tz_offset`, `product`, `type`, and on quarantine, triage and assignment `group_by=team|component`. Auto Heal keeps its own endpoints in the plugin.

---

## MCP tools

The same numbers are available to AI assistants through the [MCP server](./ai-analysis). The tools call the same functions as the page, so they agree with it, and they are read-only.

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
| `group_by` | `team` or `component`. Quarantine, triage and assignment only. Adds `byGroup`. |

`get_insights_overlap` takes only `product` and `type`. The licence rules apply: a community licence is limited to 31 days, and `get_insights_ai_accuracy` needs `auto-triage`.

---

## What Insights does not do

- No time to triage and no time to resolve. The data to compute them is not recorded.
- No single AI accuracy score.
- No weekly digest and no scheduled delivery. Insights are read on the page, through the API or through MCP.
- Heal attempts are not part of Overlap.
