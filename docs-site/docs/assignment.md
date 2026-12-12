---
sidebar_position: 12
title: Assignment
description: Assign failing tests to team members in UReport. Track ownership, send follow-up reminders, and manage assignments across builds.
---

# Assignment

:::tip[See it in a story]
How assignment, triage, quarantine and auto-heal fit together is walked through in [Life of a Failing Test](./failure-lifecycle.md).
:::

Assignment lets you assign failing tests to team members directly from the [test list](./test-analysis.md). Assignees receive an email notification, and you can send follow-up reminders when tests remain unresolved.

**What problem does it solve?** After a nightly run, a failure that "everyone has seen" is often one nobody owns. Assignment gives each failure one named person, makes the open ones visible in one place (the Assignments page and the [Insights](./insights.md) assignment area), and lets you nudge people when a failure sits for days.

**Example:** `checkout-service / nightly-regression` has 12 new failures. The team lead selects the 7 payment failures, assigns them to Sam in one action, and assigns the 5 search failures to Priya. Each person gets one email listing their tests.

:::warning[Email Required]
Assignment notifications and follow-up reminders are delivered by email. If your UReport instance does not have email configured, assignees will **not** receive any notifications (the assignment itself is still saved). Set up email in [Administration](./administration.md) (see also [Notifications](./notifications.md#email-setup)) before using this feature.
:::

---

## Overview

When a test fails, you can assign it to a specific user. The assignment stores the failure it was made for (failure token, stack trace and error message). Assigning the same test again for the same failure updates the existing assignment instead of creating a second one.

**Key properties:**
- One open assignment per test per failure: assigning again for the same test and failure re-points the assignee and refreshes the assignment date instead of duplicating. A different failure on the same test creates a separate assignment
- Assignments are scoped to a product lane (`product` + `type`). See [Product Lanes](./getting-started.md#product-lanes)
- State is `OPEN`, `CLOSE` (unassigned by hand) or `RESOLVED` (closed because the failure was triaged). Closing an assignment sends no email
- Only **admins and operators** can assign, unassign and send reminders. Viewers can see assignments but not change them
- No TTL: assignments persist until closed, resolved or deleted
- Assigning and unassigning are recorded in the audit log

---

## Assigning a Test

### Single Assignment

Right-click a failing test in the list (or open the ⋮ menu in the detail panel) and choose **Assign Test**. A dialog opens:

- **Assign to Me** assigns it to yourself, or
- search a username and click **Assign**.

The option appears on failing tests only. An email is sent to the assignee, but not when you assign to yourself.

The assigned test shows a user icon in the list; hovering shows the assignee. The test's Overview tab shows "Assigned to *user* since *date* by *assigner*". To remove it, open the same menu and choose **Unassign Test** (or **Unassign** in the dialog).

You can narrow the list with **Filters → Assigned To** (No Filter, Me, Unassigned, or another user) and group it with **Display Settings → Group By → Assignee**.

### Bulk Assignment

1. Click the **Select** button (checklist icon, List and Summary views) in the toolbar to enter selection mode
2. Check the tests you want to assign. Passing tests cannot be selected
3. A bar appears at the bottom
4. Click **Assign (N)**, search a user (type at least 2 characters), pick them and click **Assign**
5. A maximum of 50 tests are sent per request (the server enforces it)

If more than 50 tests are selected, a warning is shown and only the first 50 are submitted. Each assignee gets one email listing their tests (not sent to yourself). The same bar has **Triage (N)** and **Unassign (N)**; see [Bulk Actions](./test-analysis.md#bulk-actions).

---

## Which test shows as assigned

Assignments are loaded per lane (open assignments of the last 90 days). In Launches, an open assignment is shown on the test with the **same test UID** in that lane. The failure the assignment was made for is saved with it and is used by the server to decide whether a new assignment updates an existing one, and whether a triage closes it (see [Closed by triage](#closed-by-triage)), but it is **not** re-checked when the list is drawn.

:::tip[The assignment follows the test, not the error]
If `checkout > pay with saved card` was assigned for a timeout and later fails with a 500, the assignment still shows on it. Review it, then reassign or unassign it.
:::

When an assignment has no UID, the list falls back to matching by failure: token, then stack trace, then error message, after stripping Playwright retry counts such as `336 × ` so that `335 × waiting` and `336 × waiting` count as the same.

---

## Closed by triage

When a test is triaged, its open assignment is closed (`state: RESOLVED`, `resolved_reason: triage`) if the triage is for the **same failure** the assignment was made for: the same failure token, or the same error message when there is no token. The server does this for every manual triage, whether it comes from the Launches page or from the API, and whoever made it. Auto-triage does not close assignments. See [Life of a Failing Test](./failure-lifecycle.md#what-closes-an-assignment).

**Example:** Sam is assigned `pay with saved card`. Sam triages it as a Defect with ticket `CHK-482`. The assignment becomes `RESOLVED` automatically, and Sam's open list shrinks by one. You find it on the **Resolved** tab of the [Assignments page](#assignments-page).

---

## Unassigning

### Single
Right-click an assigned test → **Unassign Test**. This closes the assignment (`state: CLOSE`).

### Bulk
In selection mode, select assigned tests and click **Unassign (N)** in the action bar. Only tests with an existing open assignment are unassigned.

---

## Assignments Page

Open **Tests → Assignments** in the main menu (route `/assignments`). It lists assignments across all product lanes with the lane, test UID, assignee and assignment date, newest first (sortable). You can:
- Search (box "Search assignments...") by test UID, product, type or assignee username
- Open **View in Launches** to jump to the test in a new tab
- Switch between three tabs. They are visible to every user:
  - **Open**: assignments nobody has closed yet.
  - **Resolved**: assignments that closed on their own because the test was [triaged](#closed-by-triage). This tab adds **Resolved At** and **Reason** columns (reason `triage` is shown as "Triaged").
  - **Closed**: assignments someone closed by hand or unassigned (`CLOSE`).
- As an admin or operator: close an open assignment (the red × asks for confirmation). Viewers cannot close from this page.

*Example:* on Friday a team lead opens the **Resolved** tab and searches a lane to see which of this week's assignments were closed by a triage. The **Open** tab still shows what is waiting.

Each tab lists assignments by the date they were made (last 90 days), not by the date they were closed.

The page queries the last 90 days and returns up to 200 results (the API allows up to 500). A link such as `/assignments?uid=<test uid>` opens the page already searching that test, which is how [Insights](./insights.md) links to it.

---

## Follow-up Reminders

The bottom of the Launches page shows two kinds of banner, based on how long an assignment has been open:

| Level | Assigned |
|---|---|
| **aging** | 3 to 6 days ago |
| **overdue** | 7 to 13 days ago |
| **critical** | 14 or more days ago |

- **"You have N test(s) assigned to you"** with the counts per level and a **Show my tests** / **Show all tests** toggle
- When assigned tests are still failing after **3 days**, a banner with the level chips and "— send a reminder?" appears with a **Send follow-up** button

Clicking **Send follow-up** opens **Send Follow-up Emails**, which lists each assignee with their still-failing tests and a level (aging, overdue or critical). Tick the assignees to notify and click **Send emails**. Follow-up emails go only to other users, not to yourself.

**Eligibility rules for follow-up:**
- Assignment must be `OPEN` and at least 3 days old (`assign_at` ≤ now − 3 days)
- The assigned test must be failing and not triaged in the loaded build
- Admins see every open assignment of the loaded lanes. Operators see, and can remind about, only the assignments they made themselves (the server enforces this)

---

## API Reference

All endpoints are under `/api/assignment`.

| Endpoint | Method | Role | Description |
|---|---|---|---|
| `/api/assignment` | `POST` | admin, operator | Create or update a single assignment. Send the assignee as `user` (user id) or just `username`; with only a username the server looks up the id, and answers `400 User not found: <name>` if there is none |
| `/api/assignment/bulk` | `POST` | admin, operator | Bulk create/update up to 50 assignments. Each item takes `user` or `username` as above; one unknown username rejects the whole request before anything is created. Returns `{ created, updated, total }` |
| `/api/assignment/filter` | `POST` | any | Get assignments of a product+type lane (launches use this) |
| `/api/assignment/search` | `POST` | any | Search assignments with optional filters (assignments page uses this) |
| `/api/assignment/followup` | `POST` | admin, operator | Send follow-up reminder emails for given assignment IDs. Returns `{ sent }` |
| `/api/assignment/resolve/bulk` | `PUT` | admin, operator | Mark open assignments `RESOLVED` (reason `triage`) by `ids` |
| `/api/assignment/:id` | `GET` | any | Get one assignment |
| `/api/assignment/:id` | `PUT` | admin, operator | Update assignment (used for close/unassign) |
| `/api/assignment/:id` | `DELETE` | admin, operator | Hard-delete an assignment |
| `/api/assignment/comment/:id` | `POST`, `PUT` | any | Add a comment to, or replace the comments of, an assignment |

### `/api/assignment/filter` body

```json
{
  "product": [{ "product": "MY_PRODUCT" }],
  "type": [{ "type": "PLAYWRIGHT_UI" }],
  "after": "2026-01-01T00:00:00.000Z",
  "state": "OPEN"
}
```

`product` and `type` are mandatory lists. `state` defaults to `OPEN`. **`after` defaults to the current time, so always send it**, otherwise nothing older than "now" is returned. Returns all matching assignments sorted by `assign_at` descending, with no limit.

### `/api/assignment/search` body

All fields are optional: `product` and `type` (plain strings), `username`, `state` (default `OPEN`), `after` (default 90 days ago) and `limit` (default 200, maximum 500).

### `/api/assignment/bulk` body

```json
{
  "assignments": [
    {
      "uid": "AA-38 myTestName",
      "product": "MY_PRODUCT",
      "type": "PLAYWRIGHT_UI",
      "username": "john.doe",
      "user": "<userId>",
      "failure": {
        "token": "...",
        "stack_trace": "...",
        "error_message": "TimeoutError: ..."
      },
      "test_url": "https://..."
    }
  ]
}
```

If an open assignment already exists for the same `uid` + `product` + `type`, the one with the same failure (same token when both have one, otherwise the same error message) is updated (assignee re-pointed); if none has the same failure the first open one is updated. Otherwise a new assignment is created. Items missing `uid`, `product` or `type` are skipped. Max 50 per request.

### MCP

The read-only MCP tool `get_assignments` returns the same data to an AI assistant (filters: product, type, state, username, uid; newest first), and `get_insights_assignment` returns the workload numbers. See [AI Analysis](./ai-analysis.md).

---

## Data Model

| Field | Type | Notes |
|---|---|---|
| `product` | String | Product lane identifier |
| `type` | String | Test type (e.g. `PLAYWRIGHT_UI`) |
| `user` | ObjectId | Assignee user ID (required by the schema) |
| `username` | String | Assignee username |
| `uid` | String | Test UID, indexed |
| `state` | String | `OPEN`, `CLOSE` or `RESOLVED`, default `OPEN` |
| `failure` | Mixed | `{ token, stack_trace, error_message }` (required) |
| `test_url` | String | Optional link to the test in Launches, used in emails |
| `assign_at` | Date | Assignment timestamp, default now; refreshed when re-assigned |
| `assigned_by_user`, `assigned_by_username` | ObjectId, String | Who made the assignment |
| `resolved_at`, `resolved_reason` | Date, String | Set when closed by triage (`triage`) |
| `comments` | Array | Thread of comments on the assignment (`userId`, `user`, `time`, `message`, `isDeleted`) |

No TTL index: assignments do not expire automatically.

---

## Tips

- Triage the failure instead of leaving a long assignment open: triage closes the assignment and records the cause and ticket for the next person ([Triage](./test-analysis.md#triage)).
- Assignment does not stop [quarantine](./quarantine.md) or [auto-heal](./auto-heal.md); they ignore it. See [Life of a Failing Test](./failure-lifecycle.md).
- If a test passes again, its assignment stays open until someone closes it on the Assignments page.
