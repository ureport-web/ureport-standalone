---
sidebar_position: 1
title: Overview
slug: /
description: UReport is a professional test automation reporting platform. Centralise results from any CI/CD pipeline, build dashboards, track flakiness, and triage failures across your team.
---

# UReport Documentation

UReport is a professional automation reporting platform. Collect test results from any CI/CD pipeline, visualise them with dashboards, track flakiness, and keep your team focused on what matters.

For example: your `checkout-service` suites run nightly in CI, and a small reporter sends every run to UReport. In the morning you open **Overview**, see which lanes failed, triage or [assign](./assignment.md) the new failures, and let [quarantine](./quarantine.md) keep known-flaky tests out of the pass rate.

## Quick Links

- [Why UReport](./why-ureport.md) — What it does, what it does not do, and when it fits
- [Installation](./installation.md) — Self-host with Docker or bare metal
- [Getting Started](./getting-started.md) — Get an API token, then push your first test results via reporter plugin or REST API
- [Life of a Failing Test](./failure-lifecycle.md) — One failing test, followed from the first red build to the fix
- [Glossary](./glossary.md) — What lane, build, triage, quarantine, signal and the other UReport terms mean

## Core

| Page | Description |
|---|---|
| [Installation](./installation.md) | Docker Compose and bare metal setup, configuration reference |
| [Getting Started](./getting-started.md) | Reporter plugins (Playwright, Jest, Pytest, Mocha/Cypress, TestNG), the Raw API and Product Lanes |
| [Test Analysis](./test-analysis.md) | View modes, filters, triage workflow, behavior analysis, compare mode |
| [Life of a Failing Test](./failure-lifecycle.md) | How assignment, triage, auto-triage, quarantine and auto-heal fit together |
| [Insights](./insights.md) | Numbers on quarantine, triage, assignment, test speed, flaky tests and auto-heal over a period |
| [Dashboards](./dashboards.md) | Widget types, layout management, sharing, export |
| [Quarantine](./quarantine.md) | Auto-suppress flaky tests — rules, build window, lifecycle |
| [Assignment](./assignment.md) | Assign failing tests to team members, track ownership, send follow-up reminders |
| [AI Analysis](./ai-analysis.md) | LLM-powered root-cause analysis, provider setup, MCP server |
| [Administration](./administration.md) | Product lane settings, user management, presets, system settings |
| [Troubleshooting](./troubleshooting.md) | Common issues and fixes |

## Plugins

Plugins add features to the server. Some features need a licence; see [Why UReport](./why-ureport.md#trade-offs).

| Page | Description |
|---|---|
| [Auto-Heal](./auto-heal.md) | Send failing tests to an agent that proposes an AI fix, verifies it and opens a pull request |
| [Auto-Heal Playbook Examples](./auto-heal-examples.md) | Copy-paste playbook settings for Playwright, Jest or Vitest, and Pytest |
| [Auto-Triage](./auto-triage.md) | Automatically propagate investigation notes across builds with matching failures |
| [Notifications](./notifications.md) | Email alerts triggered by build results matching configurable rules |

## Agent

| Page | Description |
|---|---|
| [ureport-agent](./ureport-agent.md) | Run the agent on your own machine so Auto-Heal and Rerun can work on your code |

:::tip[Where to start]
New to UReport? Follow [Installation](./installation.md), then [Getting Started](./getting-started.md) to send a first run, then [Life of a Failing Test](./failure-lifecycle.md) to see how the pieces work together.
:::
