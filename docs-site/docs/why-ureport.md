---
sidebar_position: 2
title: Why UReport
description: How UReport compares in approach with the test analytics features of CI and test-cloud products. What it does, the trade-offs of self-hosting, and what is not built.
---

# Why UReport

Many CI platforms and test clouds now include a "test insights" or "test analytics" feature: flaky test detection, slow test lists, failure trends. This page is for someone comparing UReport with that kind of feature. It describes what UReport does, where it is a different kind of tool, and what it does not do. It makes no claims about the details of any other product; check those against the vendor's own documentation.

---

## A different starting point

Test analytics inside a CI or test-cloud product is built on the results that product runs or collects. UReport is a separate service that receives results from wherever you run tests. That has consequences, good and bad.

### What UReport does

**Vendor-neutral input.** Results arrive through reporter plugins for Playwright, Jest, Pytest, Mocha (and Cypress, which uses Mocha) and TestNG, or through the REST API (see [Getting Started](./getting-started.md)). It does not matter which CI system or cloud ran the tests. Several pipelines and tools can report into the same [Product Lane](./getting-started.md#product-lanes).

*Example:* a Playwright suite on GitHub Actions and a TestNG suite on Jenkins both report as `product: checkout-service`, with types `e2e` and `api`. Both show up side by side on **Overview**, **Launches** and in the same [dashboards](./dashboards.md).

**Quarantine with rules.** [Quarantine](./quarantine.md) is rule-based: a failure threshold over a build window, with automatic release when a test passes enough builds in a row, manual release and exemptions. While a test is quarantined it is hidden from the Launches list by default and left out of the totals and pass rate shown there; it still runs, and its stored results are not changed. Every stay is kept in a history, so [Insights](./insights.md) can show how many tests came and went and which came back.

*Example:* a rule "quarantine a test that fails 3 times within the build window of `nightly-regression`" removes a flaky checkout test from the pass rate by itself, and releases it again after it passes 5 builds in a row.

**Assignment and triage workflow.** Failures can be triaged with a cause and a ticket number (see [Test Analysis](./test-analysis.md#triage)), and [assigned](./assignment.md) to a person. [Auto-Triage](./auto-triage.md) can carry a triage to later builds with a matching failure. Insights shows the workload and how it is being used. [Life of a Failing Test](./failure-lifecycle.md) walks through how these fit together.

*Example:* a login test fails on Monday and Sam triages it as "Defect" with ticket `SHOP-123`. On Tuesday the same error appears under a different test name; Auto-Triage labels it with the same cause and ticket instead of asking someone to repeat the work.

**Auto-heal.** The [Auto-Heal](./auto-heal.md) plugin sends a repair job to a [UReport agent](./ureport-agent.md) on your machine, which applies an AI-generated fix, verifies it and opens a pull request, with the signals and reruns shown on the same Insights page.

*Example:* a selector change breaks `checkout-service` tests overnight; by morning there is a pull request with the proposed fix waiting for review.

**MCP access for AI assistants.** A read-only [MCP server](./ai-analysis.md#mcp-server) exposes build results, failures, quarantine, triage, assignment, heal data and the Insights numbers to an AI assistant, so you can ask in plain language. It is read-only by design. The same page covers [AI root-cause analysis](./ai-analysis.md) of individual failures.

*Example:* ask your assistant "what failed in `nightly-regression` last night that did not fail the night before?" and get the new failures with their error messages.

**Honest numbers.** [Insights](./insights.md) says what it cannot know. Triage and assignment have no recorded end, so they show snapshots and never a time to resolve. The AI accuracy view is a grid, not a score. The rules for "flaky" and "slower" are fixed and written down.

---

## Trade-offs

**You run it.** UReport is self-hosted (see [Installation](./installation.md)). You own the data and where it lives, but you also own the installation, upgrades, backups, scaling and access control. Users, roles and settings are managed in [Administration](./administration.md). There is no vendor SLA and no vendor on call. Support is whatever you arrange for your own deployment.

**Insights read what you report.** Speed, flakiness and the other numbers are only as good as the results sent in. A test that does not report start and end times is not measured for speed.

**Data volume is your concern.** Insights reads from the database when you open the page, with no cache. That is fine at current sizes and the data is yours to index and prune, but a very large installation is something you would need to watch.

**Some features need a licence.** In Insights, periods longer than 31 days, CSV export and AI accuracy are not in the community licence (see [Insights](./insights.md#toolbar-and-licence-limits)). Other features, such as notifications, dashboard sharing and the audit log, also depend on the licence.

---

## What is not built

- **No Slack or webhook channel.** [Notifications](./notifications.md) are sent by email only.
- **No weekly digest.** Insights are read on the page, through the API or through MCP. Nothing is sent on a schedule.
- **No time to triage or time to resolve.** The data is not recorded.
- **MCP does not write.** It cannot quarantine, assign or triage.

---

## When it fits

UReport fits best when results come from more than one place, when you want quarantine, triage and assignment to follow your own rules, when the data has to stay in your infrastructure, or when you want an AI assistant to read the results. If you run everything in one CI product, are happy with its built-in analytics and do not want to run a service, a built-in feature may be the simpler choice.
