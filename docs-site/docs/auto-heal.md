---
sidebar_position: 9
title: Auto-Heal
description: Automatically fix failing tests using AI, and rerun tests on your local agent. Auto-Heal detects failures, dispatches a repair job to an agent running on your machine, applies a code fix, verifies it passes, and opens a pull request — all without manual intervention.
---

# Auto-Heal

Auto-Heal detects failing tests, dispatches a repair job to an agent on your machine, applies an AI-generated code fix, verifies the fix passes, and opens a pull request — end to end, without manual steps.

The **Rerun** feature lets you run any test on your own agent without AI involvement — useful for verifying a test locally, reproducing a flake, or running with a different environment.

**What problem does it solve?** A red build usually means someone has to read the error, find the test, make a small fix and open a pull request. Many failures are small and mechanical (a stale selector, a missing wait, an outdated expectation). Auto-Heal does that first pass for you, so people review a ready pull request instead of starting from a red test.

**Example.** A nightly run of `checkout-service` / `nightly-regression` fails `Checkout > applies discount code` because a button label changed. Auto-Heal opens a signal, your agent checks out the repo, the AI updates the locator, runs the test (it passes) and opens the pull request `fix: auto-heal Checkout > applies discount code`. You find it in the **Signals** tab and review it like any other pull request.

Auto-Heal works alongside [Auto-Triage](./auto-triage.md) (which records known causes), [Quarantine](./quarantine.md) (which sets unstable tests aside) and the [failure lifecycle](./failure-lifecycle.md#auto-heal-tries-a-fix). Its numbers are in [Insights](./insights.md#auto-heal), and the same data is available to AI assistants through the [MCP tools](#mcp-tools).

---

## Requirements

- **License** — Auto-Heal needs the `auto-triage` license feature, the same one as [Auto-Triage](./auto-triage.md).
- **Plugin** — Install the `auto-heal` plugin from **Plugin Center** before use.
- **Role** — The **Auto Heal** page (under **Tests**) and the **My Agent** page (under **Administration**) are shown to admins and operators only. See [Administration](./administration.md#roles) for roles.
- **Agent** — At least one connected agent (global or user-owned). See [ureport-agent](./ureport-agent.md) for setup. Only needed for agent mode; external consumers use the API.

---

## Two Ways to Use Auto-Heal

| Way | Who executes the fix | Infrastructure needed | When to use |
|---|---|---|---|
| **Agent** (playbook) | ureport-agent runs a pipeline: checkout → AI fix → open PR. Each stage is optional | Install ureport-agent; configure a playbook | UReport does the git work for you, or you turn those stages off and let the AI do everything |
| **External Consumer** | Your own system — any language, any AI, any workflow | Build a poller that calls the signals API | You already have an AI automation platform and want UReport to surface failures and accept outcomes. Each signal carries a full failure snapshot (error message, stack trace) and lane history so your system has everything it needs without extra API calls. |

---

## How Auto-Heal Works

**Agent:**

```
Failing test in a build
        ↓
Trigger Auto-Heal (manual or auto-trigger on build complete)
        ↓
Plugin creates a HealSignal (status: pending → queued)
        ↓
Plugin dispatches heal_job to a connected agent over WebSocket
        ↓
Agent runs the playbook pipeline on your machine
        ↓
Agent streams progress back in real time
        ↓
Signal updated with final status (pr_created / test_failed / bug_confirmed / error)
```

**External Consumer mode:**

```
Failing test in a build
        ↓
Auto-trigger fires (dispatch_mode: external in lane settings)
        ↓
Plugin creates a HealSignal (status: open)
        ↓
Your system polls GET /api/ai/heal/signals?status=open
        ↓
Your system claims the signal: POST /signals/:id/claim
        ↓
Your system processes the fix (any language, any AI)
        ↓
Your system reports the outcome: PUT /signals/:id
```

Everything after the trigger is autonomous. You review the result in the **Signals** tab.

### Agent Dispatch Priority

1. A connected **global agent** on the same server worker is used first.
2. If none, the plugin broadcasts via cluster IPC — other workers check their global agents.
3. If still no global agent, the triggering user's own **personal agent** is used as fallback.
4. Jobs are never sent to another user's personal agent.

Auto-triggered signals have no triggering user, so they only ever go to a **global agent**. A personal agent only receives signals that its owner triggers by hand.

Each agent kind has its own waiting line: the global agent works through the signals nobody's personal agent took, and every personal agent works through its owner's signals, in parallel with everyone else's.

Global agents **only** receive `heal_job` messages. Rerun jobs always go to the triggering user's personal agent — a global agent never handles a rerun.

### One Job at a Time

The agent executes **one job at a time** — this is a global limit, not per product lane. If a second job arrives while one is running, the agent ignores it and it stays `queued` in UReport until the running job finishes and the server dispatches the next one.

The workspace is still organized per product lane (separate checkout directories), so multiple lanes can have their own repos cloned — but they are worked on sequentially, not in parallel.

### Dispatch and Recovery

A **manual** trigger (a person clicks **Auto heal**) immediately tries to send the job over WebSocket. The signal status reflects what happened:

| Signal status after trigger | Meaning |
|---|---|
| `queued` | Job sent to agent — agent has received it but not started yet |
| `no_agent` | No connected agent found — job was not sent |

An **auto-triggered** signal in agent mode is created as `pending` and is handed to the global agent when that agent connects or finishes its current job, so the wait can be long when the agent is idle and already connected. Restarting the agent re-dispatches it at once. If your auto-triggered signals stay `pending`, this is why.

**Stuck signal recovery:** When an agent reconnects (sends its `hello` handshake), the server re-dispatches signals still in `pending` or `queued` state. A global agent is given all the signals of the global line. A personal agent is given its owner's oldest waiting signal, and the next ones follow as each finishes. This handles the case where the agent was offline when the signal was created or crashed mid-job.

If a second `heal_job` arrives while the agent is busy, the agent drops it — there is no agent-side queue buffer. The signal stays `queued` in UReport.

The server handles this in two ways:
1. **On job completion** — when the agent finishes a job and sends its `result`, the server immediately dispatches the next oldest waiting signal of that agent's line to the same agent.
2. **On reconnect** — when an agent reconnects and sends its `hello`, the server re-dispatches as described above.

This means triggering multiple heals in quick succession works correctly — they are processed one by one in the order they were created.

### Queue Limits and Position

- **Queue limit:** At most 20 signals may be in `pending` or `queued` state in the global agent's line, and at most 10 in the line of one user's personal agent. A manual trigger over the limit returns HTTP 429.
- **Queue position:** When a signal is queued, the API response includes a `queuePosition` field (1 = next to run in its line). The UI displays this as **Queue #N** on the status badge so you can see where in line your signal is.

### Watchdog

A server-side watchdog runs every 5 minutes. Any heal signal still in `running` state after **240 minutes** is automatically marked `timed_out`. This ensures the queue never gets permanently blocked by a hung agent job.

Heal and rerun signals are deleted automatically **90 days** after they are created.

### Agent Disconnect

If an agent disconnects while a job is running, the server immediately marks that signal `error` with the message `Agent "<name>" disconnected while job was running`. Other queued signals remain in the queue and are re-dispatched when the agent reconnects. Running reruns of that agent are set to `error` the same way.

---

## Playbooks

A **playbook** defines what the agent does when a heal job is dispatched. You configure playbooks once and reuse them across any test.

**Example.** A playbook named `Playwright + GitHub` checks out `checkout-service` on `main`, installs dependencies, asks Claude to fix the failing spec and run it with `npx playwright test {test.file}`, then opens a pull request. The lane `checkout-service` / `nightly-regression` points at this playbook for auto-trigger (see [Auto-Trigger](#auto-trigger)). Copy-paste settings for common stacks are in [Playbook Examples](./auto-heal-examples.md).

### Stages are optional

A playbook is a pipeline of up to three stages: **Checkout**, **AI Fix** and **Create PR**. Each stage can be turned off, at least one must stay on.

| You want | Settings |
|---|---|
| UReport to clone, branch, fix and open the pull request | All three stages on. The PR token stays in the playbook and is never given to the AI. |
| To use a repo that is already on the agent | Checkout off. See [AI Fix on its own](#ai-fix-on-its-own). |
| To handle git yourself, or let the AI do it | Create PR off. Say in the instructions what the AI should do with git. If that needs a token, the AI has to be given it, for example as a required environment variable. |

---

## Guided Pipeline Stages

### Stage 1 — Checkout

Clones the repository (first run) or fetches and resets it (subsequent runs), then creates a new branch for the fix.

| Setting | Description |
|---|---|
| **Git Remote URL** | SSH or HTTPS URL used to clone the repo (e.g. `git@github.com:org/repo.git`) |
| **Branch Prefix** | Prefix for the fix branch name (required; the form suggests `fix/auto-`). The branch is `<prefix><test-name-slug>/<last 8 characters of the signal ID>`, for example `fix/auto-checkout-applies-discount-code/3fa9c2d1` |
| **Base Branch** | Branch to branch off from (required; the form suggests `main`). If not found, the agent detects the remote default. |
| **Install Command** | Optional command to run after checkout (e.g. `npm ci`, `pip install -r requirements.txt`). It runs on every job and is stopped after 5 minutes. |

The agent stores one workspace per product lane under `repo_path`:
```
/tmp/ureport-agent-workspace/
  myapp__e2e/          ← cloned for myapp / e2e lane
  myapp__regression/
```

Git credentials must already be configured on the agent machine — no credentials are stored in UReport.

---

### Stage 2 — AI Fix

Sends the failing test details to an AI model and applies the returned code changes to the workspace.

| Setting | Description |
|---|---|
| **Provider** | **Claude CLI (recommended)** (`claude-cli`, Anthropic) or **Gemini CLI** (`gemini-cli`, Google). |
| **Model** | `gemini-cli` only — model flag passed to the Gemini CLI (e.g. `gemini-2.5-pro`, optional). Not used for `claude-cli`, which takes its model from its own config. |
| **Instructions** | Prompt sent to the AI describing what to fix. Supports test variable placeholders (see below). Required when the stage is on. Has **Write** and **Preview** views (Markdown). |
| **Max Attempts** | Total tries, including the first (1–5, default 2; 1 = try once, 2 = one retry). Each failed attempt resets the files it changed and the next one starts from the original code with the previous failure output as context. |

Both providers run as a CLI process in the agent's workspace directory. They have native file tools to explore the repo, apply changes, run the test, and self-report whether it passed via `testPassed` in their JSON output.

- **`claude-cli`** — runs `claude --print --output-format json <prompt>`. The CLI must be installed and logged in on the agent machine.
- **`gemini-cli`** — runs `gemini -p <prompt> --yolo [--model <model>]`. The CLI must be installed on the agent machine and authenticated.

Each CLI call is stopped after 30 minutes by default. Change it with `claude_cli_timeout_minutes` or `gemini_cli_timeout_minutes` in `ureport-agent.yml`, see [ureport-agent](./ureport-agent.md#configuration).

#### Authentication for AI Providers

| Provider | Authentication |
|---|---|
| `claude-cli` | Browser OAuth — run `claude` once on the agent machine to log in. Credentials stored in `~/.claude/`. The agent does not require an API key. |
| `gemini-cli` | `GEMINI_API_KEY` env var on the agent machine (the agent's `ureport-agent.yml.example` lists it as the key for this provider). |

#### Instructions Placeholders

All placeholders are resolved by the plugin before dispatching.

| Placeholder | Value |
|---|---|
| `{test.name}` | Full test name / title |
| `{test.file}` | Repo-relative path to the test file |
| `{test.uid}` | Test unique identifier |
| `{test.error_message}` | Last error message |
| `{test.stack_trace}` | Stack trace |
| `{test.tags}` | All tags, space-joined |
| `{test.tags[0]}` | First tag (`[1]` is the second, and so on; empty when there is no such tag) |
| `{test.components}` | All components, space-joined |
| `{test.components[0]}` | First component |
| `{test.teams}` | All teams, space-joined |
| `{test.teams[0]}` | First team |
| `{test.customRelation.KEY}` | Any custom relation field |
| `{test.info.KEY}` | Any raw test info field |
| `{lane.product}`, `{lane.type}` | Product and type of the failing build |
| `{build_number}` | Build number |
| `{build.browser}`, `{build.device}`, `{build.platform}` | The build's browser, device and platform (empty when the build has none) |
| `{signal_id}` | ID of the heal signal |
| `{triggered_by}` | The UReport user who triggered the heal, or `ureport-auto-heal` for an automatic one |

Use **Test run** in the playbook editor (see [Managing Playbooks](#managing-playbooks)) to see every placeholder filled in for a real failing test before you save.

#### How to Run

A section titled `## How to Run` in the instructions tells the AI exactly how to run the test. Lines inside a fenced block are run as written, and unfenced text is read as context (for example "pass the browser from the test name as `--project`"). The AI runs it to verify its own fix, so put the exact command there. Without this section the AI searches the repo for how to run the test. The trigger dialog shows the resolved section as **How to Run (preview)**.

```markdown
The test "{test.name}" in {test.file} fails with:
{test.error_message}

Fix the cause. Do not delete or skip the test.

## How to Run
CI=1 npx playwright test {test.file}
```

#### Required environment variables

If the test needs a login or token (for example `STAGE_USER`, `STAGE_PASSWORD`), list only the **names**, one per line, under **Required environment variables** in the playbook. Set the values on the agent, in the shell that starts it or in its `env_file`. The values are never stored in UReport or sent to the AI as text, and a job fails at once, naming the missing variables, when the agent has no value for one. Names use letters, digits and `_` and cannot start with a digit; a playbook can list up to 50. See [Credentials for playbooks](./ureport-agent.md#credentials-for-playbooks).

---

### Stage 3 — Create PR

Commits the changes, pushes the fix branch, and opens a pull request.

| Setting | Description |
|---|---|
| **PR Title Template** | Title of the PR. Supports `{test.name}` and other test placeholders. Default: `fix: auto-heal {test.name}`. |
| **Target Branch** | Branch the PR merges into (required; the form suggests `main`). |
| **API Token** | Required. Personal access token for the git host: GitHub (repo scope), GitLab (`api` scope), or a Bitbucket app password / repository access token. Stored in the playbook, not on the agent. |
| **Username** | Bitbucket only — required when using a Bitbucket app password. Leave blank for repository access tokens. |
| **Create PR even if test still fails** | Opens a PR whose title starts with `[WIP]` if the test still fails after the last AI attempt. The signal is still `test_failed`, with the PR link. Useful to capture partial progress. |

The provider is **auto-detected** from the Git Remote URL (HTTPS, `ssh://` and `git@host:path` forms all work). Nothing is selected in the playbook:

| Remote host | Opens a | Notes |
|---|---|---|
| `github.com` | GitHub pull request | |
| `gitlab.com` | GitLab merge request | Nested groups (`group/subgroup/project`) are supported. |
| `bitbucket.org` | Bitbucket Cloud pull request | The repository's **default reviewers** are added automatically (see below). |
| Your own GitHub Enterprise or self-managed GitLab host | Same as above | Add the host to `git_hosts` in the agent's `ureport-agent.yml`. See [Self-hosted Git](./ureport-agent.md#self-hosted-git). |

If the remote host is not recognised, the agent stops **before** pushing anything and reports `Unsupported git host "<host>"`, so no stray branch is left behind. Bitbucket Server / Data Center and Azure DevOps are not supported.

#### Default reviewers (Bitbucket Cloud)

Bitbucket does not add default reviewers to pull requests created through its API, so the agent looks them up (repository and project level) and adds them to the PR. You do not configure anything in the playbook.

- The user that owns the API token is left out, because Bitbucket does not allow the author to review their own PR.
- If no default reviewers are configured, or they can't be read, the PR is still created without reviewers. A reviewer problem never fails the heal.
- Reading default reviewers needs **repository read** permission on the token in addition to pull request write. Without it the agent log shows `Could not read default reviewers (403)` and the PR has no reviewers.
- GitHub and GitLab PRs are created without reviewers.

The PR body includes the AI analysis, a diff summary, the original error, and a link back to the UReport signal.

---

## AI Fix on its own

With Checkout and Create PR off, the agent starts the CLI with your instructions and the failing test details, and the AI decides how to explore the repo, fix the test and run it. Use it when the repository is already on the agent machine, or when you want the AI to handle git itself.

If the CLI reports `testPassed: true`, staged changes are kept and the signal status becomes `completed`.
If `testPassed: false`, the signal becomes `test_failed`.

:::info
With Create PR off the agent does not commit or push. The run stops at `completed` with staged changes, and the staged diff is shown in the signal detail. Ask the AI to commit or push in the instructions if you want that.

If you tell the AI to open the pull request itself and it reports the pull request URL (and the test passed), the signal ends as `pr_created` with that link instead.
:::

:::warning[Existing repo required]
With Checkout off, the AI works in the folder set as `repo_path` in the agent's `ureport-agent.yml`, so that repository must already be there. An agent has one `repo_path`, so lanes that need different repositories should keep Checkout on.
:::

---

## Signal Statuses

Each Auto-Heal run creates a **HealSignal** that tracks progress from dispatch to outcome. The statuses depend on the dispatch mode of the signal.

### Agent mode

The server sends the job to a connected ureport-agent. The agent reports progress and the final outcome back over the WebSocket.

| Status | Set by | Final? | Meaning |
|---|---|---|---|
| `pending` | Server | No | Created, waiting to be dispatched to an agent. |
| `queued` | Server | No | Sent to the agent, which has not started it yet. |
| `running` | Agent | No | The agent is executing the pipeline. |
| `pr_created` | Agent | Yes | A fix was applied, the test passed and a pull request was opened (by the Create PR stage, or by the AI itself when the instructions asked for it). |
| `completed` | Agent | Yes | The run finished **without a pull request**. This covers three cases. See [When no pull request is created](#when-no-pull-request-is-created). |
| `test_failed` | Agent | Yes | A fix was tried and the test still fails. A WIP pull request is opened only if **Create PR even if the test still fails** is on. |
| `error` | Agent | Yes | The run could not finish. For example a stage failed, or the agent refused the job. `errorDetail` says why. |
| `timed_out` | Server | Yes | The signal stayed `running` for more than 240 minutes. The watchdog marks it. |
| `no_agent` | Server | Yes | No connected agent was available at dispatch time. |

`bug_confirmed` is not used in agent mode. The bundled agent never reports it. It exists for [external consumers](#external-consumer-api).

An agent that cannot take a job reports it to the server, and the signal moves to `error` with an explanation. It does not stay `queued`. This happens when the job signature does not match (`signing_secret` on the agent versus `HEAL_SIGNING_SECRET` on the server) or when the job type is not in the agent's `accept_job_types`. A job that arrives while the agent is busy is not refused. It stays `queued` and is sent again when the agent finishes its current job.

### External mode

Your own system claims the signal and reports the outcome through the [External Consumer API](#external-consumer-api). The server and the agent are not involved.

| Status | Set by | Final? | Meaning |
|---|---|---|---|
| `open` | Server | No | Created, waiting for an external consumer to claim it. |
| `claimed` | Consumer (`POST .../claim`) | No | A consumer claimed it and is working on it. Only a `claimed` signal can be updated. |
| `pr_created` | Consumer (`PUT`) | Yes | A fix was applied and a pull request was opened. Needs `pr_url`. |
| `completed` | Consumer (`PUT`) | Yes | The test passes and no pull request is needed. Needs `rerun_passed: true`. Optional `completion_reason`. |
| `test_failed` | Consumer (`PUT`) | Yes | A fix was tried and the test still fails. |
| `bug_confirmed` | Consumer (`PUT`) | Yes | The failure is a real product bug. Needs `bug_report.summary`. With `bug_tracking_url`, the affected tests are auto-triaged. |
| `error` | Consumer (`PUT`) | Yes | The consumer could not process the signal. Send `error_detail`. |
| `timed_out` | Consumer (`PUT`) | Yes | The consumer gave up waiting. |

The server does not time out `open` or `claimed` signals. A consumer that never reports leaves its signal `claimed`.

### When no pull request is created

`completed` means the run ended without a pull request and without an error. Use the signal detail to tell the cases apart:

| Case | Agent mode | External mode |
|---|---|---|
| The AI found nothing to change, so the branch is identical to the base branch | `completed`. The Create PR stage shows as skipped, and the AI analysis is on the signal. No branch is pushed. | `completed`, with `rerun_passed: true` if the test passes. |
| The test passes without a code change (flaky) | `completed`, `completion_reason: flaky`. UReport also marks the test as PASS (rerun pass). | `completed` with `completion_reason: flaky` and `rerun_passed: true`. UReport marks the test as PASS. |
| The failure cannot be reproduced | `completed` | `completed` with `completion_reason: not_reproducible` |
| Create PR stage is turned off in the playbook | `completed` | Not applicable |
| Create PR is off and the CLI reports the test passing | `completed`. Changes stay staged, nothing is committed or pushed. | Not applicable |
| The failure is a real product bug | Not reported by the bundled agent | `bug_confirmed` |
| A fix was tried and the test still fails | `test_failed` | `test_failed` |

The bundled agent sets `completion_reason: flaky` only for the flaky case above. `not_reproducible` is for external consumers.

In agent mode the test is marked PASS only when the agent saw it pass itself (the AI ran the test and it passed) **and** the AI changed no files. A `completed` run with staged changes, or where the test was never run, leaves the test status unchanged.

---

## Managing Playbooks

Go to **Tests → Auto Heal → Playbooks** tab. The page has three tabs: **Playbooks**, **Signals** and **Reruns**.

- **New playbook** — Create a new playbook (admin only).
- **Edit** — Modify an existing playbook (admin only).
- **Delete** — Permanently remove a playbook (admin only).
- **Active toggle** — Enable or disable a playbook. Disabled playbooks cannot be selected for new heal jobs.
- **Used by** — Shows which lanes use the playbook for auto-trigger (click one to open its settings), or "Not used by any lane". Check it before you delete or switch off a playbook.

Operators can view playbooks but cannot create, edit, or delete them. A playbook needs at least one stage on.

In the playbook editor, **Test run** shows what the playbook would send to an agent for a real failing test, using your unsaved edits: your template on the left, the same text with that test's values filled in on the right. Nothing is saved or dispatched.

Ready-made settings for Playwright, Jest, Vitest and Pytest are in [Playbook Examples](./auto-heal-examples.md).

---

## Triggering Auto-Heal

### Manual Trigger

Use it for a one-off: a failure the auto-trigger skipped (for example one an exclusion rule covers), or a test you want fixed right now.

From the **Launches** page: open a build, open a failing test, and click **Auto heal** in the **Agent** group of the actions bar. The **Trigger Auto-Heal** dialog lists the active playbooks; pick one, optionally click **Full preview** to see the resolved repo, branch, PR title and instructions, then click **Trigger heal**. The test's **Auto Heal** tab keeps the history of earlier signals for that test.

The signal appears immediately in the **Signals** tab with status `pending` → `queued` as the job is dispatched.

:::info[Open external signal for the same test]
If the lane uses `external` dispatch and the test already has an `open` signal that no consumer has claimed, the manual trigger hands **that** signal to the agent instead of creating a duplicate (the response is `200`, not `201`). Two cases are refused with `409`: an external consumer claimed the signal in the meantime, or no agent is connected — in that case the signal is left `open` for your consumer.
:::

The **Auto heal** button is visible when at least one agent is connected — either a global agent or your own personal agent. A manual trigger works whatever the lane's auto-trigger settings say: it ignores lane scopes and exclusion rules and always uses agent mode.

On the **Signals** tab, an `open` external signal has an **Auto Heal with my agent** button (when your personal agent is connected) that hands it to your agent instead of waiting for the external consumer.

### Auto-Trigger

Auto-Heal can fire automatically when a build completes. It runs **after auto-triage** so that already-triaged tests are excluded before signaling.

**Enable auto-trigger:** go to **Settings → Product lanes**, edit the product/type lane (see [Administration](./administration.md#product-lane-settings)), and open the **Auto-Heal** section. Save a new lane first, then configure auto-heal. The section is split into blocks, each with its own title:

| Block | What it holds |
|---|---|
| **Dispatch** | Turn Auto-Heal on, choose the dispatch mode and, for agent mode, the playbook. |
| **Lanes** | Which builds auto-heal runs on. |
| **Which failures to heal** | The criteria a failure must meet. |
| **Exclusions** | Tests that never open a signal. Rules save as soon as you add them. |
| **Additional instructions** | External dispatch mode only. |
| **Max signals per analysis** | A cost cap per build analysis. |

| Setting | Default | Description |
|---|---|---|
| **Enable Auto-Heal** | off | Turn on auto-trigger for this lane. |
| **Dispatch Mode** | `agent` | **Agent** — dispatch to ureport-agent via WebSocket. **External** — create `open` signals for your own consumer to poll and process. |
| **Playbook for auto-trigger** | — | Agent mode only, required. The playbook used when auto-heal fires on build complete. Manual heal from test detail always uses agent mode, whatever this says. The setting lists active playbooks only and says when there are none. |
| **Lanes** | none | Lane scopes. Auto-heal only runs on builds that match an **enabled** scope, so with none turned on it runs on nothing. A scope has an optional name and any of version, team, browser, device, platform, platform version, stage and extras. A blank scope matches every lane of the product and type; every field you set has to equal the build's value. A scope can be turned off without deleting it. Manual heal from test detail ignores scopes. |
| **New failures only** | on | Only trigger for tests that did **not fail** in the previous build of the same lane (a regression) — skips known persistent failures. With no previous build in the lane, every failure counts as new. |
| **Not quarantined** | off | Skip tests that are already in [Quarantine](./quarantine.md) when the build finishes. A test that this same build pushes into quarantine can still get one signal; it is skipped from the next build on. |
| **Cooldown for the same failure (days)** | 7 | Cooldown (1–90 days). A test with the same error in the same lane is skipped while it has a signal that is in progress, claimed or closed (completed, bug confirmed, test failed) within this many days. A signal with an open PR blocks until the signal itself is deleted (90 days after it was created), whatever this says. A different error is a new problem and is not blocked. Signals that ended in `error`, `timed_out` or `no_agent` do not block, so those are retried. |
| **Stop after N errored signals in a row** | 2 | A test whose last N signals in the same lane all ended in `error` (typically a test that cannot run in the agent container) gets no new signal, so it stops opening a new story every build. The count is per test and lane (0–10), whatever the error text was; any signal that did not error resets it. 0 turns it off. A manual trigger still works. |
| **Skip build above failure rate (%)** | 0 (off) | Mass-failure guard (0–100). When more than this percent of a build's tests fail, the environment is probably down, so auto-heal skips the whole build instead of opening a signal per test. Counts every failing test of the build, before exclusion rules. Needs the build's test total; if it is missing the guard does nothing. |
| **Skip if failed in last (builds in a row)** | 3 | Shown when **New failures only** is off (0–5). Skip a test if it failed in this many consecutive prior builds (likely a real bug, not a flaky fix candidate). Set to 0 to disable. With fewer prior builds than this number (a new lane), the check is skipped. |
| **Exclusions** | none | Tests that never open a signal: by error message, test UID, or file / path. See [Exclusion rules](#exclusion-rules). Applies to both dispatch modes. Manual heal from test detail is not affected. |
| **Additional instructions** | — | External dispatch mode only. Markdown, copied onto every signal as `additionalInstructions` for your consumer to pass to its AI. Agent mode takes its instructions from the playbook. |
| **Max signals per analysis** | 10 | Cap (1–50) on how many signals one analysis (one build completion event) creates. This is **not** a total for the lane. See the note below. |

:::warning[Max signals is per analysis, not per lane]
The limit applies to a single build analysis. Every build that completes in the lane is analysed on its own and can create up to this many signals. If 5 builds complete in the same lane with the limit set to 5, you can end up with up to 25 signals. Signals from earlier builds are not counted, and each signal runs one AI agent. The only de-duplication is per test: a test with the same error that already has a signal within the cooldown (7 days by default, see **Don't repeat the same failure for N days**) is skipped. To control cost, use a low limit together with **New failures only**, **Skip if failed in last (builds in a row)** and a narrow lane scope.
:::

#### Filtering Order

On each build completion, auto-trigger determines the **final status per test UID** — when a test has multiple runs (retries), only the last run counts. Then it applies these exclusions in order:

1. **Final status is not FAIL** — tests that ultimately passed (including via rerun) are excluded. Before anything else, the whole build is skipped if more than **Skip build above failure rate (%)** of its tests failed.
2. **Exclusion rule** — excluded if an active [exclusion rule](#exclusion-rules) of the product and type covers this build's lane and matches the test.
3. **Active auto-triage coverage** — excluded if the test has a non-expired auto-triage record (`is_auto_triaged: true`) **and** the current failure fingerprint matches the investigated pattern. See [Triage exclusion rules](#triage-exclusion-rules) below.
4. **Quarantined** — excluded if `exclude_quarantined` is on and the test is already quarantined when the build finishes (quarantine evaluated by this same build is not seen yet).
5. **Not a new failure** — excluded if `new_failures_only` is on and the test's final status in the previous build (same lane) was also FAIL. With no previous build in the lane, the test is kept.
6. **Persistent failure** — excluded if `max_prior_failures > 0` and the test failed in all of the last N consecutive builds.

#### Exclusion Rules

An exclusion rule keeps a test from ever opening a signal. Use one for tests auto-heal cannot fix, for example specs that cannot be rerun in your environment, or a known error that no code change will cure.

**Where to manage them.** In **Settings → Product lanes**, edit the lane, then open the **Exclusions** block of the **Auto-Heal** section. It appears once Auto-Heal is enabled and the lane has been saved. Rules save immediately, separately from the lane's **Save** button.

**From a test.** A failing test's detail panel has **Exclude from auto-heal** (shown whenever the Auto-Heal plugin is installed, even with no agent connected). It opens the same dialog with the test's UID and the lane of that run filled in, so the rule covers exactly that lane. Widen the lane before saving if you want more.

##### What a rule contains

| Field | Meaning |
|---|---|
| **What to look at** and **Match** | The target and how to compare it, see below. |
| **Value** | What to compare with: at most 500 characters, and at least 3 unless the match is `Equals`. |
| **Reason** | Required, at most 500 characters. Also decides how rules are grouped in the list. |
| **Expires** | Optional. The rule stops applying at the end of the chosen day. |
| **Applies to** | The product and type (set from the lane) and, optionally, one lane: version, team, browser, device, platform, platform version, stage and extras, the same lane scope used by auto-heal lanes, quarantine and notifications. Leave every field blank to cover every lane of the product and type. |

| Target | What it looks at | Match options |
|---|---|---|
| **Error message** | The failure's error message (not the stack trace) | `Equals`, `Contains`, `Starts with`, `Ends with`, `Regex` |
| **Test UID** | The test UID, exact and case sensitive | `Equals` |
| **File / path** | The test's file or path. A rule matches when either one matches; a test with neither is never matched. Backslashes count as slashes, and a leading `/` in the stored path does not matter for `Contains`. | `Equals`, `Contains`, `Starts with`, `Ends with` |

Text matching ignores case, except for the test UID. A UID rule matches one test case, so to exclude a whole spec file use a **File / path** rule. A product and type can have at most 500 rules.

:::warning[Regex limits]
`Regex` is only available for error messages, because a crafted pattern can make a regex engine very slow. A regex can be at most 200 characters, repeat counts up to 100, and a product and type can have at most 20 regex rules. These are refused when you save, with the reason: nested repetition such as `(a+)+`, alternation or optional parts inside a repeated group such as `(a|b)+`, backreferences, and lookahead or lookbehind. Every regex match also has a 50 ms time limit: a rule that goes over it is skipped for that build, logged as a warning, and never excludes a test. Prefer `Contains`, `Starts with` or `Ends with` when they are enough.
:::

##### Preview

While you fill in the dialog, **What this matches now** shows what the rule would exclude in the **latest run of each lane it covers** (up to 10 lanes): how many tests match, how many of those are failing now, the first few matching tests with their status, and, for several lanes, a count per lane. It warns when the rule matches more than a quarter of the tests in the runs it looked at (once there are at least 8). It only sees the latest run of each lane, so a spec that was not in that run does not count, even though the rule still applies to future runs.

##### Working with a long list

- **Groups.** Rules that share a **reason** (and were added by the same kind of source, a user or an agent) are shown as one group, with a header such as "Cannot fix token · 2 rules · by admin · matched 3 failures". Nothing is configured for this: type the same reason to keep a batch together. The match ignores case and surrounding spaces. A group shows its first 10 rules, then **Show the other N rules**. Groups start folded, and a single rule is shown as it is.
- **Search and filters.** From 6 rules the list gets a search box and filter chips: **All**, **Active**, **Expired**, **Added by agent** and **Not matched yet**, each with a count. The search matches the value, reason, author, target and lane, and every word you type has to match. While you search or filter, every group is open.
- **Deleting.** A rule has its own delete button. A group's header has one too, which deletes the rules of the group after a single confirmation. With a search or filter on, it deletes only the rules you can see. You can only delete what you are allowed to, see below.

##### How often a rule has worked

Each rule shows **Matched N failures** and the date it last matched, or **Not matched yet**. This is counted by auto-trigger every time a build is processed. "Not matched yet" does not mean the rule is wrong: no build may have failed with a matching test since it was created, auto-heal may be off, or no enabled lane may have covered the build. The server log also records how many failures were excluded in each build.

##### Who can do what

Only an admin can create a rule that can match many tests (error message or file / path), edit a rule, or delete a rule that someone else made, which includes every rule an agent added. Any signed-in user can exclude a single test by UID and delete the rules they made themselves.

##### External consumers

An external consumer can add a rule for the test of a signal it claimed, see [4. Exclude a test that cannot be healed](#4-exclude-a-test-that-cannot-be-healed-optional). These rules show **Added by agent** in the list.

If the rules cannot be read when a build completes, that build is skipped and an error is logged, so tests meant to be excluded never reach an AI by accident.

:::note
The older per-lane "skip failures whose error message matches" list is no longer used. Recreate those rules as **Error message** exclusions.
:::

#### Triage Exclusion Rules

Auto-trigger skips a test when its **current failure is already covered by a valid triage record**: an [auto-triage](./auto-triage.md) record, or a triage a person made by hand. A person who triaged a failure has already decided what it is, so UReport does not spend an AI run on it again.

*Example:* Sam triages `checkout > pay with saved card` as "Defect" with ticket `SHOP-123`. The next nightly build fails the same test with the same error, so no signal is created. If it later fails with a different error, that is a new problem and a signal is created.

| Condition | Signal created? | Reason |
|---|---|---|
| Triaged by a person, current failure has the **same** error fingerprint | No | A person already decided what this failure is. A manual triage does not expire |
| Triaged by a person, current failure has a **different** error fingerprint | Yes | New failure mode, so it needs a new look |
| Triaged by a person as a [custom state](./test-analysis.md#custom-states) with a TTL, TTL **expired** | Yes | Coverage lapsed, so the failure is eligible again |
| Auto-triaged (TTL valid, or no review period, and within the source age limit), current failure matches the same error fingerprint | No | Auto-triage is covering this exact failure pattern |
| Auto-triaged (TTL valid), current failure has a **different** error fingerprint | Yes | New failure mode, so it needs a new look |
| Auto-triaged (TTL **expired**) | Yes | Coverage lapsed, so the failure is eligible again |

:::info[Source age limit]
Auto-Heal reads the **Source age limit** from [Auto-Triage settings](./auto-triage.md#enable-and-configure) (same lane) to decide when an **auto-triage** record is too old. Auto-triage records older than this limit no longer suppress heal signals, even if their TTL has not elapsed. This includes records with no review period (`ttl: -1`, token matches and promoted matches): nothing suppresses signals for ever. Manual triage records are not subject to the limit.

If Auto-Triage is not enabled or its settings have never been configured, Auto-Heal defaults to **30 days**.
:::

:::tip[Triage status and heal signals]
A test can show as **triaged** in the UI and still get a heal signal when it now fails with a **different** error than the one that was triaged. To suppress heal for a test whatever its error, add an [exclusion rule](#exclusion-rules).
:::

#### Failure Grouping

Before creating signals, auto-trigger groups the remaining candidates by **error fingerprint** (first stable line of error/stack trace, with line numbers and addresses stripped). One signal is created per group — the newest test in the group is the primary; the others are recorded as `affectedTestUids`. This prevents creating dozens of signals when a single root cause affects many tests.

The playbook for auto-trigger is the one chosen on the lane. Each signal keeps a copy of the playbook as it was when the signal was created, so editing the playbook later does not change signals already waiting.

Dedup for external mode: if an `open` signal already exists for a test with the same error fingerprint, the new trigger is skipped. If the error fingerprint changed (new failure mode), the existing signal is updated with fresh build context.

---

## Viewing Signals

Go to **Tests → Auto Heal → Signals** tab. A strip at the top shows the week at a glance: signals this week, the share **resolved**, how many are **in flight now** and the **longest wait**, with a **View insights** link to [Insights](./insights.md#auto-heal). Below it, the list can be filtered by status (grouped, with a search by test name) and each row shows:
- Test name and product lane
- Current status (live — refreshable)
- Result summary (e.g. PR branch name, error detail, bug severity) and a **View PR** link
- Duration from trigger to completion
- Trigger time

Click the **detail icon** on any signal to open the full signal view — including per-stage output, AI analysis, the diff, test output, and history of previous signals for the same test.

Admins can delete signals (one at a time, or several selected). Operators have read-only access.

### On the Launches Page

A test row shows what auto-heal did with it:

| Icon | Meaning |
|---|---|
| Heart, green | The latest signal created a PR, or completed with a passing rerun |
| Heart, blue | A signal is in flight: pending, queued, running, or (external mode) open |
| Heart, purple | An external consumer claimed the signal |
| Heart, orange | A bug was confirmed, or an agent run **Completed · not verified**: it finished without a PR and without proof that the test passes |
| Heart, red | The latest signal failed, errored, timed out or found no agent |
| Heart, faded | The signal is from an earlier build, not this one |
| Heart with a minus, grey | An [exclusion rule](#exclusion-rules) covers this failing test, so auto-heal opened no signal. Hover to read the rule's reason |
| Heart with an x, grey | Auto-heal is off for this test's lane, or no enabled [lane scope](#auto-trigger) covers it, so no signal is opened for any test there |

Hover a heart to see the status. A completed signal also shows its reason when it has one, for example "Completed · Flaky". A test never shows both a heart and a rule marker for the same run. If it has a signal for this run, only the heart shows: a user started auto-heal by hand (manual heals ignore rules), or the rule was added after the signal. The grey heart shows only when the test has no signal, or its latest signal is from an earlier build. For the same reason, the **Excluded** filter leaves those tests out.

The **Auto Heal** filter in the launches toolbar appears once the launch has at least one signal or excluded test. Nothing selected shows every test, and clicking the selected button again goes back to that. The buttons are:

| Filter | Shows |
|---|---|
| **Current** | Tests auto-healed in this build (they show a heart) |
| **Active** | In flight: running, queued, pending, open or claimed |
| **Completed** | The heal of this build has finished, whatever the result |
| **Historical** | Tests healed only in an earlier build (no heart, or a faded one) |
| **Excluded** | Failing tests an exclusion rule skips |

A dropdown next to them has the finer choices:

| Group | Filter | Shows |
|---|---|---|
| In progress | **Queued**, **Running**, **Claimed** | Signals in that one state |
| Result | **PR / Fix** | A PR was created, or a verified completion with no reason |
| Result | **Bug Confirmed** | A product bug was confirmed |
| Result | **Flaky**, **Not Reproducible** | Completed with that reason |
| Other | **Never Healed** | Failing tests with no signal, and not excluded. These are the ones auto-heal has not looked at yet |
| Auto rerun | **Rerun passed**, **Rerun failed**, **Rerun running**, **Never rerun** | Your own latest [rerun](#rerun) of the test. Shown only when you have reruns |

Apart from **Never Healed**, **Excluded** and the rerun filters, the filters look at the test's latest signal (**Current** and **Completed** at the signal of this build).

---

## External Consumer API

Use this when `dispatch_mode` is set to `external` in the lane's auto-heal settings. Your system acts as the repair agent — UReport surfaces failures; your system processes them and reports outcomes.

### Authentication

Use a standard UReport API bearer token (same as the REST API). Pass it as `Authorization: Bearer <token>`.

**Example.** A lane `checkout-service` / `nightly-regression` is set to **External** dispatch. Your internal automation polls for `open` signals every few minutes, claims one as `fixer-bot-v1`, asks its own AI to fix the test, opens its own pull request and reports `pr_created` with the URL. UReport never needs to reach into your network.

### 1. Poll for Open Signals

```
GET /api/ai/heal/signals?status=open
```

Filter by lane:
```
GET /api/ai/heal/signals?status=open&product=MyApp&type=E2E
```

Other filters: `dispatch_mode` (`agent` or `external`), `test_id`, `test_uid`, `since` (ISO date) and `limit` (default 50, at most 1000). Results are newest first.

Each signal in the response includes everything your system needs to process the fix without additional API calls:

| Field | Description |
|---|---|
| `testName`, `testUid`, `testFile` | Which test failed |
| `product`, `type` | Which lane |
| `buildId` | Build where the failure was detected |
| `failureGroupId` | Error fingerprint hash (stable across runs with same root cause) |
| `affectedTestUids` | Other tests in the same error group (same root cause) |
| `failureSnapshot.errorMessage` | Error message captured at trigger time |
| `failureSnapshot.stackTrace` | Stack trace captured at trigger time |
| `additionalInstructions` | The lane's additional instructions at trigger time, or `null` when none are set. Pass it to your AI along with the failure context. |
| `laneHistory` | Array of `{ buildNumber, status, startTime }` for the last 10 prior builds in this lane — tells you whether this is a new regression or a recurring failure |

#### Reading `laneHistory`

`laneHistory` is ordered newest-first. Each entry is one prior build's outcome for this test UID.

```json
"laneHistory": [
  { "buildNumber": 142, "status": "PASS", "startTime": "2024-10-28T..." },
  { "buildNumber": 141, "status": "PASS", "startTime": "2024-10-27T..." },
  { "buildNumber": 140, "status": "FAIL", "startTime": "2024-10-26T..." }
]
```

- All recent builds `PASS` → this is likely a new regression introduced in the triggering build — a strong fix candidate.
- Mixed or all `FAIL` → the test has been failing on and off; your system may want to apply different logic (investigate root cause, skip, or escalate).

:::info
`failureSnapshot` is captured at trigger time. If the test has been rerun since then, the snapshot reflects the state when the signal was created, not the latest rerun result.
:::

### 2. Claim a Signal

Atomically transitions the signal from `open` → `claimed`. Returns 409 if already claimed or not open.

```
POST /api/ai/heal/signals/:id/claim
{ "claimed_by": "my-system-v1" }
```

`claimed_by` is required. An optional `external_ref` (for example a ticket ID) is stored on the signal.

### 3. Report the Outcome

After your system processes the fix, report the result:

```
PUT /api/ai/heal/signals/:id
```

Required field:
- `status` — one of `pr_created`, `test_failed`, `bug_confirmed`, `completed`, `error`, `timed_out`

Only a signal that is `external` and `claimed` can be updated; anything else returns 409.

Optional fields by status:

| Field | When to use |
|---|---|
| `pr_url` | Required for `pr_created` — URL of the opened pull/merge request |
| `branch` | Branch name (for `pr_created`) |
| `diff_summary` | Short description of code changes applied |
| `test_output` | Test runner output from the run |
| `attempted_diff` | Diff that was tried (for `test_failed`) |
| `agent_analysis` | Explanation of why the fix failed or what was found |
| `bug_report` | Required for `bug_confirmed` — object with `summary` (required) and optionally `reproduction_steps`, `expected_behavior`, `actual_behavior`, `affected_component`, `severity` (`P1`, `P2` or `P3`) and `evidence` |
| `bug_tracking_url` | For `bug_confirmed` — URL to Jira/GitHub issue. UReport auto-triages affected tests with this link. |
| `error_detail` | Error description (for `error`) |
| `external_ref` | Any external reference (ticket ID, PR mirror URL, etc.) |
| `rerun_passed` | `true` if your system ran the test and it passed. UReport marks the test as PASS with `is_rerun=true`. Required (and only valid) with `completed`. |
| `completion_reason` | Optional, only valid with `completed`: `flaky` (passed on retry, intermittent) or `not_reproducible` (could not reproduce the failure). Shown next to the status in signal detail; put the explanation in `agent_analysis`. |
| `ai_provider` | AI provider name (informational, shown in signal detail) |
| `ai_model` | AI model name (informational, shown in signal detail) |
| `input_tokens` | Token count (informational, shown in signal detail) |
| `output_tokens` | Token count (informational, shown in signal detail) |

#### Auto-Triage on Bug Confirmed

When you report `status: bug_confirmed` with a `bug_tracking_url`, UReport automatically creates InvestigatedTest records for the primary test and all `affectedTestUids`, linking them to the tracking URL. This prevents auto-trigger from re-signaling the same known bug on the next build.

### 4. Exclude a Test That Cannot Be Healed (optional)

If your system finds that a test cannot be auto-healed, it can stop UReport from raising signals for it again:

```
POST /api/ai/heal/signals/:id/exclude
{ "reason": "Needs a manual environment change" }
```

The signal must be `external` and `claimed`. UReport builds the rule itself: this test (UID), in the exact lane of the signal's build, so your system cannot widen it. The rule is marked as added by an agent, links back to the signal, never expires, and can only be deleted by an admin. Asking twice returns the same rule (`created: false`). The signal stays `claimed`, so report its outcome with `PUT /api/ai/heal/signals/:id` as usual.

---

## Rerun

The **Rerun** feature lets you run a test on your personal agent without AI involvement. It is useful for:
- Reproducing a failure locally
- Verifying a fix before committing
- Running with a specific environment or config

**Example.** `Checkout > applies discount code` failed in the `nightly-regression` lane. Before you spend time on it, click **Auto rerun**: your agent runs `npx playwright test tests/checkout.spec.ts` against staging. If it passes, the test is marked as passed by rerun and you know it was a flake. If it fails with the same error, you have a reproducible failure to investigate or hand to Auto-Heal.

Rerun jobs are always sent to **your own personal agent** — not a global agent. You must have a connected personal agent for rerun to work.

### Rerun Configs

Before triggering a rerun, you must set up at least one **Rerun Config**. Go to the **My Agent** page (**Administration → My Agent**) and open the **Rerun configs** section, then click **Add config**.

Each config defines:

| Field | Description |
|---|---|
| **Name** | A label to identify this config (useful when you have multiple per lane) |
| **Product / Type** | The lane this config applies to. Multiple configs can share the same lane. |
| **Repo Mode** | `local` — agent `cd`s into a local path and does no git operations, so keep it up to date yourself. `checkout` — agent clones on the first run and pulls on every later run. |
| **Local Path** | (local mode) Absolute path on the agent machine to `cd` into |
| **Git Remote URL** | (checkout mode) Remote URL to clone |
| **Base Branch** | (checkout mode) Branch to pull/reset to |
| **Install Command** | (checkout mode) Optional command to run after checkout (e.g. `npm ci`) |
| **Environment Variables** | `KEY=VALUE` pairs exported before the command runs. Supports placeholders. |
| **Command** | The shell command to run the test. Supports placeholders. |
| **Timeout** | Maximum minutes before the agent kills the command (1–60 in the form; the server default is 10). |

Rerun configs are **private** — other users cannot see or use them.

#### Placeholders

Supported in both **Command** and **Environment Variables**. The form lists `{test.file}`, `{test.name}` and `{test.uid}`. The server resolves the same placeholders as playbook instructions (see [Instructions Placeholders](#instructions-placeholders)), for example `{test.tags}`, `{test.customRelation.KEY}`, `{build.browser}` and `{lane.product}`.

| Placeholder | Value |
|---|---|
| `{test.name}` | Full test name / title |
| `{test.file}` | Repo-relative path to the test file |
| `{test.uid}` | Test unique identifier |

Example command: `npx playwright test {test.file} --grep "{test.name}"`

#### Multiple Configs per Lane

You can create multiple configs for the same product/type lane — for example, one for staging and one for production. When triggering a rerun with multiple configs on the same lane, a picker appears in the confirmation dialog so you can choose which config to use.

Use **Duplicate** on any existing config to quickly create a variant.

### Triggering a Rerun

1. Open a failing (not passing) test in **Launches**. **Auto rerun** only shows when your personal agent is connected.
2. Click **Auto rerun** in the **Agent** group of the actions bar.
3. The **Confirm Rerun** dialog shows a preview of the resolved repo, environment variables and command. You can edit the command for this run only.
4. If multiple configs exist for this lane, select the one to use.
5. Click **Trigger rerun**.

The rerun signal appears next to the button with a live status tag. If the run fails or errors, click the status tag to expand the exit code and terminal output inline. All your reruns are also listed on the **Tests → Auto Heal → Reruns** tab (they are private to you), and the **Auto rerun** filters of the launches toolbar use them.

When a rerun passes (exit code 0), the test is marked as passed by rerun, like setting it to pass by hand. When it fails or times out, the test keeps its status and is only marked as rerun.

### Rerun Signal Statuses

| Status | Meaning |
|---|---|
| `pending` | Created, waiting to be dispatched |
| `queued` | Dispatched — agent has received the job |
| `running` | Agent is executing the command |
| `passed` | Command exited with code 0 |
| `failed` | Command exited with non-zero code |
| `timed_out` | Command exceeded the configured timeout and was killed |
| `error` | Agent encountered an error before or during execution |
| `no_agent` | No personal agent connected at dispatch time |

### Dispatch Behavior

Like Auto-Heal, there is no server-side queue for reruns. The job is sent immediately over WebSocket on trigger.

Unlike Auto-Heal, **rerun signals are not automatically re-dispatched** when your agent reconnects. If your agent was offline or disconnected before picking up the job, the signal stays stuck at `queued`. Trigger a new rerun to retry.

| Scenario | Result |
|---|---|
| Agent connected at trigger time | Signal → `queued` → agent picks up → `running` |
| Agent offline at trigger time | Signal → `no_agent`, not retried |
| Agent disconnects after `queued` but before starting | Signal stays `queued` — trigger a new rerun |
| Agent disconnects while running | Signal → `error` immediately |

### Queue Limits and Position

- **Queue limit:** At most 5 rerun signals per user may be `pending` or `queued` at once. Triggering more returns HTTP 429.
- **Queue position:** The status badge next to **Auto rerun** shows **Queue #N** when your rerun is waiting.
- **Sequential dispatch:** After a rerun completes, the server automatically dispatches the next `pending`/`queued` rerun for the same user to the same agent — no manual re-trigger needed. Your agent works on one job at a time, so your own heal signals and reruns share it; when a rerun finishes the next rerun goes first, then a waiting heal signal.

### Watchdog

The server-side watchdog runs every 5 minutes and marks any rerun signal stuck in `running` for more than **90 minutes** as `timed_out`.

---

## RBAC

| Action | Admin | Operator |
|---|---|---|
| View playbooks | ✓ | ✓ |
| Create / edit / delete playbooks | ✓ | — |
| Toggle playbook active | ✓ | — |
| Trigger Auto-Heal on a test | ✓ | ✓ |
| View signals | ✓ | ✓ |
| Delete signals | ✓ | — |
| Exclude a single test (UID) from auto-heal | ✓ | ✓ |
| Create / edit exclusion rules on error message or file / path | ✓ | — |
| Delete exclusion rules | ✓ | own rules only |
| Create / edit / delete rerun configs | ✓ | ✓ (own only) |
| Trigger rerun | ✓ | ✓ |
| Access /auto-heal page and My Agent page | ✓ | ✓ |
| Create / revoke global agent tokens | ✓ | — |
| Create / revoke your own agent token | ✓ | ✓ |

Both roles require the auto-heal license and the `auto-heal` plugin to be installed. The External Consumer API only needs a valid API token; hand-triggering and viewing are open to any signed-in user at the API level, the UI shows the page to admins and operators.

---

## MCP Tools

AI assistants connected through the [MCP server](./ai-analysis.md#available-mcp-tools) can read auto-heal data without opening the UI (read-only):

| Tool | Use it to |
|---|---|
| `get_heal_summary` | Summarise a lane over the last N days: signals by status, PRs, flaky and bug outcomes, who triggered them, time to finish, common failure groups and latest PRs |
| `get_heal_signals` | List signals for a lane |
| `get_heal_signal` | Read one signal in full |
| `get_heal_exclusions` | List the exclusion rules of a lane |

`get_new_failures` and `get_tests` also attach the latest heal signal of each failure, so an assistant does not re-fix a test that already has a pull request.

---

Next: [ureport-agent →](./ureport-agent.md)
