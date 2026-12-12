---
sidebar_position: 4.5
title: Life of a Failing Test
description: Follow one failing test from the first failing build to a fix. Shows how assignment, triage, auto-triage, quarantine and auto-heal fit together, and what each one changes in UReport.
---

# Life of a Failing Test

[Assignment](./assignment.md), [triage](./test-analysis.md#triage), [quarantine](./quarantine.md) and [auto-heal](./auto-heal.md) all touch a failing test, and people mix them up. The short version:

|                | Question it answers                                        | Who or what does it                                                | Changes the pass rate?                                                 |
| -------------- | ---------------------------------------------------------- | ------------------------------------------------------------------ | ---------------------------------------------------------------------- |
| **Assignment** | Who is looking at this failure right now?                  | A person assigns a person                                          | No                                                                     |
| **Triage**     | Why does it fail, and where is the ticket?                 | A person (or [auto-triage](./auto-triage.md) copying a person's work) | No, it is still not counted as passed                                  |
| **Quarantine** | Should this test stop cluttering the list and the numbers? | A [rule](./quarantine.md#quarantine-rules), automatically                                              | Yes, a quarantined test is left out of the pass rate shown in Launches (the header also shows the rate with them included) |
| **Auto-heal**  | Can a fix be attempted without a human?                    | An [agent](./ureport-agent.md), on a new failure                                         | No                                                                     |

They are independent. A test can be assigned, triaged, quarantined and healed at the same time. The story below shows when each one comes into play.

---

## Every path a failing test can take

Read each line left to right. Steps can stack: a test can be assigned, triaged and quarantined at the same time.

**Pass rate** says what the path does to the pass rate shown in Launches: **counts** means the test stays in the total and is not counted as passed (a triaged test has its own status and colour, but it is still not a pass), **left out** means it is hidden and not counted, **passes** means it counts as passed.

### Nobody does anything

| Path  | What you see       | Pass rate | Next                                       |
| ----- | ------------------ | --------- | ------------------------------------------ |
| Fails | Shows as a failure | counts    | Nobody owns it yet. Assign it or triage it |

### A person steps in

| Path                                    | What you see                                                        | Pass rate | Next                                                                  |
| --------------------------------------- | ------------------------------------------------------------------- | --------- | --------------------------------------------------------------------- |
| Fails → Assign                          | Shows who is looking at it. Still shown as a failure                | counts    | Waiting for that person to investigate                                |
| Fails → Assign → Triage                 | Triage badge with cause and ticket. The assignment closes by itself | counts    | Known issue with an owner (the ticket)                                |
| Fails → Triage                          | Triage badge with cause and ticket                                  | counts    | Known issue. The same failure in other tests is labelled the same way |
| Fails → Assign → Unassign               | Back to unowned                                                     | counts    | Pick someone else, or triage it                                       |
| Fails → Assign → test passes next build | Passes again, but the assignment stays open                         | passes    | Close it on the Assignments page                                      |
| Fails → Triage → test passes next build | Passes again. The triage stays on the record and applies again if the same failure returns            | passes    | Nothing to do                                                         |
| Fails → local Auto rerun → passes       | Rerun pass from your own [agent](./ureport-agent.md). It is your rerun (the Agent filter lists your own reruns)            | passes    | Probably flaky. Nothing else changes                                  |
| Fails → local Auto rerun → fails again  | Still a failure, rerun output attached                              | counts    | Assign or triage it                                                   |

### It runs by itself

| Path                                          | What you see                                                                                                                                                                                                        | Pass rate | Next                                                                              |
| --------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------- | --------------------------------------------------------------------------------- |
| Fails → Auto-triaged                          | Cause and ticket copied from an earlier triage ([auto-triage](./auto-triage.md)) that has the same failure token, error message or stack trace. A token match has no review period (it still stops applying once it is older than the Source age limit). A message or stack match expires after the Review TTL (5 days by default) | counts    | If it expires and the test still fails, it is matched again or waits for a person. **Promote** makes it permanent, **Undo** removes it |
| Fails → Quarantined                           | Hidden from the list. Still runs every night                                                                                                                                                                        | left out  | See the Quarantine page for why                                                   |
| Fails → Triage → Quarantined                  | Hidden. The triage stays on the record                                                                                                                                                                              | left out  | Once the cause is fixed and it passes, quarantine ends by itself                  |
| Fails → Quarantined → passes again → Resolved | Counts in the pass rate again                                                                                                                                                                                       | passes    | If it fails again it is quarantined again                                         |

### Auto-heal tries a fix

| Path                                   | What you see                                                                                  | Pass rate | Next                                                                    |
| -------------------------------------- | --------------------------------------------------------------------------------------------- | --------- | ----------------------------------------------------------------------- |
| Fails → Auto-heal → passes on rerun    | Completed: flaky or not reproducible. Shown as a rerun pass. No code was changed              | passes    | Nothing to do. Watch it if it keeps coming back                         |
| Fails → Auto-heal → pull request       | A fix PR is open for the test                                                                 | counts    | Review and merge the PR                                                 |
| Fails → Auto-heal → fix did not work   | Test failed: a fix was tried and the test still fails                                         | counts    | Needs a person: assign or triage                                        |
| Fails → Auto-heal → real product bug   | Bug confirmed, with a ticket link. Affected tests are triaged with it                         | counts    | The product team owns the ticket                                        |
| Fails → Auto-heal → error or timed out | Nothing was tried. The signal shows an error                                                  | counts    | Needs a person. Auto-heal stops retrying a test after 2 errors in a row |
| Fails → no auto-heal                   | Marked as excluded (a rule covers it) or not in an auto-heal lane. The test detail says which | counts    | Needs a person. You can still run Auto-heal by hand                     |

---

## The story

The nightly build of `checkout-service / nightly-regression` runs `checkout > pay with saved card`. We follow it for three weeks.

### Night 1: it fails for the first time

Build #120 finishes at 02:00 and the test fails with `Timeout waiting for #pay-button`.

- It shows up in Launches as a **new failure**: it passed in #119.
- **[Auto-triage](./auto-triage.md)** looks for an earlier investigation with the same failure token, error message or stack trace and finds none. The test stays untriaged.
- **[Auto-heal](./auto-heal.md)**, if the lane has it turned on, sees a new failure that no triage record (manual or automatic) covers and opens a signal. The agent reruns the test. Say it passes on the rerun: the signal ends as _completed, flaky_, and the test shows a rerun pass. Nobody had to do anything.

Say the rerun fails too. The signal ends as _test failed_ and the failure stays on the list for a human.

### Morning: someone takes ownership

The team lead opens [Launches](./test-analysis.md), sees the failure and **assigns** it to Sam (right-click → **Assign Test**). Sam gets an email if email is set up.

Assignment only says "Sam is looking at this". It does not explain the failure and it does not hide the test.

An assignment is saved with the failure it was made for. If the same test fails again tomorrow, the assignment is still there. Assigning the same failure again updates it instead of adding a second one, and a triage closes it only when the triage is for the same failure.

### Sam finds the cause and triages

Sam opens the test, reads the error and finds a real defect: the pay button is rendered after a slow API call. Sam **triages** the test as a _Defect_ and enters the ticket `ABC-1234` (see [Triage](./test-analysis.md#triage)).

What happens:

- The test now carries a triage badge with the cause and the ticket. It has its own triage status and colour, separate from a plain failure, but it is still not counted as passed, so the pass rate does not improve.
- **The assignment is closed.** The question "who is looking at this" is answered, because the ticket now owns the problem. (The server does this for every manual triage. See [what closes an assignment](#what-closes-an-assignment).)
- Triage is saved against the failure, and **auto-triage** reuses it so nobody triages the same root cause twice. After each build, UReport takes every failing test that nobody has triaged and compares it with the recent investigations in the lane (30 days by default), newest first. It tries, in this order, and the first match wins:
  1. **Failure token**: an identifier of the failure that the test reporter attaches. The same token means the same failure.
  2. **Error message**: the full message must be identical, character for character.
  3. **Stack trace**: the full stack trace must be identical. Only used when Sam's triage compares by stack trace.

  On a match UReport copies Sam's cause and ticket onto the test and marks it auto-triaged, with the match type. A token match has no review period (it still stops applying once it is older than the Source age limit). A message or stack match expires after the Review TTL (5 days by default), after which the test is checked again on the next build. Auto-triage must be turned on for the lane (**Settings → Product lanes →** the lane **→ Auto-Triage**, where the 30-day lookback is "Source age limit" and the 5 days is "Review TTL"), and it never uses "similar" matches, only exact ones. A manual triage itself does not expire; only auto-triaged copies and custom states do.

### The next nights: still failing, but known

Builds #121 to #125 fail the same way.

- The failure is no longer new, and it is already triaged, so nobody needs to look at it again.
- **Auto-heal** skips it. A test whose failure is covered by an auto-triage record gets no signal, and a test that failed in the previous build is not a new failure anyway.
- The pass rate still includes it. A triaged test is known, not forgiven.

### Day 5: it keeps failing, so quarantine takes over

The [quarantine rule](./quarantine.md#quarantine-rules) says "3 failures in the last 10 builds". The test reaches that threshold, so it is **quarantined** automatically.

- It still runs every night and results are still stored.
- It is hidden from the Launches list by default and left out of the pass rate shown there. Use **Filters → Quarantined Tests** (*Both* or *Quarantined Only*) to see it again; the header also shows the pass rate with quarantined tests included.
- The triage and the ticket stay. Quarantine is about the numbers, triage is about the cause.

Quarantine is the only one of the four that changes your headline pass rate, and it is the only one nobody has to do by hand.

### Week 3: the fix lands

The ticket is fixed and the test passes for a few builds in a row. If the rule has [auto-resolve](./quarantine.md#auto-resolve) on, it **resolves** the quarantine by itself, and the test counts again.

If it fails again later, the same rule quarantines it again, and the Quarantine page shows "Quarantined 2 times". The old triage may have expired by then. A new failure with a different error is a new problem and goes through the same steps.

---

## What each tool is for

**Assignment**: a to-do. Use it when a failure needs a person. It is short-lived and ends when the failure is understood or the assignment is closed.

**Triage**: knowledge. Use it to record why a test fails, with the ticket. It lives on after the person moves on, and it spreads to other tests with the same failure.

**Quarantine**: noise control. Use it, or rather let the rule use it, when a test fails so often that it hides real regressions. It does not fix or explain anything.

**Auto-heal**: a first responder. It tries to fix or confirm a new failure before a human has to. It stays out of failures that are already known (auto-triaged, same error), tests that failed last build (when **New failures only** is on, the default), and any test or lane you have excluded.

---

## What runs when a build finishes (technical)

This is the order the server runs things, for people who need to know why a test got a signal, a triage or a quarantine and another did not.

![Order of operations when a build finishes: quarantine and auto-triage start together, auto-heal waits for auto-triage, then the agent reruns the test](/img/failure-order.svg)

1. When the build is saved, the server starts the **quarantine** evaluation and fires the build-complete event in the same step. Neither waits for the other.
2. **Auto-triage** listens to the build-complete event. When it finishes (even if it found nothing to do), it fires a second event.
3. **Auto-heal** listens to that second event, so it always runs **after auto-triage** and sees its results. It does not wait for quarantine, so a quarantine that this same build causes may not be visible to it yet.
4. For each failing test, auto-heal runs these checks in order. The first one that fails means no signal for that test:

| #   | Check                | What it asks                                                                                                                      |
| --- | -------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| 1   | Lane on              | Is auto-heal enabled for the lane and does an enabled scope cover this build?                                                     |
| 2   | Mass failure         | Did more than the set share (**max failure rate**, off by default) of the build's tests fail? If so the whole build is skipped, because the environment is probably down |
| 3   | Exclusion rule       | Does a path, uid or error rule cover the test?                                                                                    |
| 4   | Triaged              | Is there a valid triage record (manual or auto-triage) with the same error?                                                       |
| 5   | Quarantined          | Only when the lane's **Not quarantined** switch is on (off by default): is the test quarantined?                                                                       |
| 6   | New failure          | Only when **New failures only** is on (the default): did the test pass in the previous build of the lane?                                                                              |
| 7   | One signal per error | Tests with the same error share one signal, at most 10 groups per build (the lane's **Max signals per analysis**, 1 to 50)                                                           |
| 8   | Cooldown             | Is there a signal for the same test and error in the last 7 days (**dedup days**), or did its last 2 signals end in error (**max consecutive errors**, 0 turns it off)?                         |

All of these are lane settings under **Settings → Product lanes →** the lane **→ Auto-Heal**. See [Auto-Heal](./auto-heal.md) for the full list.

A manual Auto-heal run from the test detail skips most of these checks.

---

## What closes an assignment

| Action                                                         | Assignment                         |
| -------------------------------------------------------------- | ---------------------------------- |
| Triage the test, in Launches or through the API (same failure) | Closed                             |
| Unassign (context menu or bulk)                                | Closed                             |
| Quarantine the test                                            | Stays open                         |
| Auto-triage copies a triage onto the test                      | Stays open                         |
| The test passes again                                          | Stays open until someone closes it |
| Triage is for a different failure than the assignment          | Stays open                         |

A manual triage closes the open assignment of the same test **when it is for the same failure** (same failure token, or the same error message when there is no token). That holds whether the triage is made on the Launches page or through the API; the server does it, so the two behave alike. Similar tests triaged together are handled one by one the same way. Auto-triage does not close an assignment on purpose: it is a provisional guess that expires, and the person assigned has not confirmed it. Close those on the **Assignments** page.

---

## Quick answers

**I triaged a test. Why did the pass rate not change?** A triaged test gets its own triage badge and status, so it no longer looks like a plain failure in the list. But it is still not a pass: the pass rate is passed tests divided by all tests, and a triaged test is not counted as passed. It also stays in the list. Quarantine is the one that hides a test and leaves it out of the pass rate.

**The test is quarantined. Do I still need to triage it?** Yes, if you want the cause on record. Quarantine removes it from the numbers, not from the backlog.

**Why did auto-heal not open a signal for this failure?** The usual reasons: the failure is already auto-triaged with the same error, the test failed in the previous build too, a recent signal exists for the same error (cooldown), an [exclusion rule](./auto-heal.md#exclusion-rules) covers it, or the lane is not one auto-heal runs for. The test detail names the rule or the lane when it applies.

**Someone assigned me a test, and now it is triaged by someone else. Is it still mine?** No. Triaging an assigned test closes its assignment, whoever triages it and whether it is done in Launches or through the API, so it drops off your open assignments. The exceptions: the triage is for a different failure than the one you were assigned, or it was copied by auto-triage. Then the assignment stays open and you should close it yourself on the **Assignments** page.

**Does assigning a test stop auto-heal or quarantine?** No. They do not look at assignments.

**Where do I see everything I own?** Open **Tests → Assignments** for open, resolved and closed assignments, **Tests → Triaged** for triaged tests, **Tests → Quarantined** for quarantined tests and **Tests → Auto Heal** for signals (admins and operators, when the auto-heal plugin is installed). [Insights](./insights.md) counts each of them over time, and an AI assistant can answer the same questions through the read-only MCP tools in [AI Analysis](./ai-analysis.md).

**I want one view of what needs a person today.** Use the **Summary** view in [Launches](./test-analysis.md#summary-view): it counts failures with no owner, triage, quarantine or active heal as "need attention".
