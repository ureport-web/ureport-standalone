---
sidebar_position: 5
title: Dashboards
description: Build custom test reporting dashboards in UReport. 14 widget types including heatmaps, flakiness tables, build history, top failures and Insights numbers. Supports sharing, a TV presentation mode and PDF export.
---

# Dashboards

Dashboards provide customisable views of test data using a grid of configurable widget types. Create personal or shared dashboards for single-project monitoring or cross-project comparison.

**What problem they solve.** The Launches page answers "what happened in this build?". A dashboard answers "how is this product doing over time?" and stays on screen for a team. For example, a "Checkout regression" dashboard can hold a Build History Bar of the nightly UI lane, a Status Pie of the latest run, a Heatmap of pass rate per component and a Top Tests table of the most-failing tests, so the morning stand-up needs one tab. Dashboards read the same builds and tests as the rest of UReport, grouped by [product lane](./administration.md#product-lane-settings) (a product + type + team/browser/device/platform/stage combination).

:::info[Who can do what]
Any signed-in user can view dashboards. Creating a dashboard, cloning one and generating a share link need the **admin** or **operator** role (see [Administration](./administration.md#roles)). Editing a dashboard (adding, changing or deleting widgets, moving them) is for an admin, or for an operator on a dashboard they created. Everyone else sees an "owner" note instead of the *Add widget* button.
:::

---

## Creating a Dashboard

1. Open **Dashboards** in the sidebar and click **Create dashboard**
2. Enter a **name** and an optional description
3. Tick **Make public so others can view it** to share it with every signed-in user (leave it unticked to keep it private to you)
4. Choose how **Product lanes** work:
   - **One product lane** (a single-product dashboard) — every widget uses the same lane, chosen once on the next step. Changes to the dashboard filter apply to all widgets at once, and widgets are quicker to create.
   - **Any product lane** (a flexible dashboard) — each widget chooses its own lane. Use this for cross-product or cross-team dashboards. It takes more setup per widget.
5. For *One product lane*, click **Next** and pick the lane, then **Create dashboard**
6. Click **Add widget** to start building — choose a widget type, configure it, and add it to the grid

Dashboard layouts auto-save as you make changes. Rename a dashboard, or edit its description, by clicking it (on the card, the list row or the dashboard title).

The Dashboards page has two tabs, **My dashboards** and **Shared dashboards** (other people's public dashboards), a search box, a product filter, and a Cards or List view. The **...** menu on a card has *Delete*. A cloned dashboard is named "Clone of ...".

:::note[Dashboard limit]
Your licence may cap how many dashboards you can have. At the limit the **Create dashboard** and clone buttons are disabled with a tooltip, and a banner shows how many dashboards are hidden. See [Administration](./administration.md) for licence keys.
:::

---

## Dashboard Filters

In a **One product lane** dashboard, the **Filters** button in the dashboard header opens a drawer that applies across all widgets simultaneously. The button shows how many filters are active, for example **Filters (2)**. The drawer has the same lane selector used everywhere in UReport: Product and Type (required), Team, Version, Browser, Device, Platform, Platform Version, Stage and any extra parameters, each accepting several values, plus **Apply Preset Product lanes** to load a saved [preset](./administration.md#presets). Click **Apply** to use the filters and **Clear all** to reset. The share icon in the drawer copies a URL that carries the filter state, so you can bookmark or send a specific view.

**Example.** The dashboard is on `Checkout / UI`. Choose Browser = `Firefox` and click Apply: every widget now shows only Firefox builds. Choosing both `Chrome` and `Firefox` matches several lanes, so widgets switch to [aggregated lanes](#aggregated-lanes-auto-detected).

:::caution[Layout locks while filtered]
While any dashboard filter differs from the dashboard's own lane, drag and resize are disabled (the layout is saved for the unfiltered view). Clear the filters to edit the layout again.
:::

Each widget can also filter by test relations (team, component, tag, custom fields): click the widget's **Filter** icon (shown on widgets that support it) and pick values; active filters appear under the widget header.

---

## Product Lane Configuration

Understanding how product lanes are configured — and what happens when fields are left empty — is essential for getting accurate data in each widget.

### How Product Lane Resolution Works

Each widget resolves its data source in this priority order:

1. **Widget-level product lane** — if the widget has its own product lane configured in the editor, that takes precedence over everything else. **Only available in Any product lane dashboards** — the Product Lane panel is hidden in One product lane dashboards because all widgets inherit the dashboard-level filter.
2. **Dashboard-level query** — if no widget-level override exists and the dashboard has a product lane selected (One product lane), the widget inherits it.
3. **Additional lanes** — a list of extra product lanes for side-by-side comparison. Can coexist with the primary lane above. Each entry fetches data independently.

If **none of the above is configured**, the widget renders empty — it has no data source to query.

### Required vs Optional Fields

| Field | Required | Behaviour when empty |
|---|---|---|
| **Product** | ✅ Yes | Widget will not fetch data |
| **Type** | ✅ Yes | Widget will not fetch data |
| **Team** | No | **Wildcard** — matches builds from all teams |
| **Version** | No | **Wildcard** — matches all versions |
| **Browser** | No | **Wildcard** — matches all browsers |
| **Device** | No | **Wildcard** — matches all devices |
| **Platform** | No | **Wildcard** — matches all platforms |
| **Stage** | No | **Wildcard** — matches all stages |
| **Extras** | No | **Wildcard** — no extra-field filtering |

:::info
Leaving an optional field empty is **not** the same as filtering for null — it means the field is excluded from the query entirely, so all values (including null, blank, and any non-null value) are included.
:::

### Single Lane

The most common configuration. Specify a `product` + `type` combination, optionally narrowed by team, stage, version, etc. The widget fetches the N most recent builds matching that filter exactly.

**Example**: Product = `Reporting`, Type = `API`, Stage = `Staging`, Version = `v1.2` → returns the last N builds for that exact combination.

When the filter matches exactly **one** distinct product lane combination, the widget operates in single lane mode.

:::caution[Subset trap]
Leaving an optional field empty does **not** select a "parent" lane — it is a wildcard that matches all values. If you configure `Product=UReport, Type=UI, Stage=Staging` with Version left empty, and your data contains builds for `v1.1`, `v1.2`, and `v1.3`, the filter matches three distinct combinations and aggregation mode is triggered automatically. There is no way to target "all versions as a single combined lane" in single-lane mode once multiple versions exist in the data. Your options are:

- Specify an explicit version to stay in single-lane mode
- Accept aggregation mode (data pooled as Σ 0, Σ 1, … indices)
- Use **Break aggregation** (Build History Bar only) to show each version as its own independent series
- Use **Single series** (Build History Bar only) to show all matched builds as one flat chronological series
:::

### Aggregated Lanes (auto-detected)

When you configure a product lane filter but **leave one or more optional fields empty**, the filter may match multiple distinct lane combinations in your data — for example, leaving Browser empty when you have Chrome, Firefox, and Safari builds all under the same product/type.

UReport detects this automatically when you apply a filter. If exactly one lane combination matches, the widget shows a normal single-lane view. If more than one matches, it switches to **aggregated lanes mode** — all matching sub-lanes are pooled together.

In aggregation mode:
- The chart uses `Σ 0`, `Σ 1`, … labels on the X-axis, where each index represents the Nth most recent run across all matched sub-lanes.
- Clicking a bar or data point opens an overlay listing each individual sub-lane build that contributed to that data point.
- **Some widget types are hidden** — Summary Card widgets and Test Analysis Table do not support aggregation and are removed from the widget type dropdown. You must configure a single-lane filter to use those widget types.

**Example**: Product = `Reporting`, Type = `API`, Browser = *(empty)* — if Chrome, Firefox, and Safari builds all exist for this product/type, the widget automatically aggregates them.

**Impact per widget**:
- **Build History Bar** — each bar represents combined counts across all matched sub-lanes for that run index
- **Status Pie / Triaged Pie** — combined test counts from the latest run across all matched sub-lanes
- **Heatmap** — each row pools tests from all matched sub-lanes for that run index
- **Treemap / Relations Group By** — tests from the latest run across all matched sub-lanes, pooled before grouping
- **Trend Insights** — trend computed from the aggregated pass rate across all matched sub-lanes
- **Top Tests Table** — unaffected; queries by product/type regardless of sub-lane count

### Multi-Lane

Supported by widgets that show side-by-side comparisons (**Build History Bar** and **Relations Group By**). Add extra product lanes in the widget editor under **Multiple Product Lanes**. Each lane is fetched independently and rendered as a separate series.

**Example**: Lane 1 = `Checkout / UI / Chrome`, Lane 2 = `Checkout / UI / Firefox`, Lane 3 = `Checkout / UI / Safari` → three independent series on the same chart.

When multiple lanes are configured:
- A **Grid View** toggle appears in the widget header — shows all lanes as small charts side-by-side.
- A **single view** shows one lane at a time; use the grid view to see all simultaneously.
- On Build History Bar, a play/pause button rotates through the lanes automatically. Tick **Auto-Rotate Lanes on Load** in the editor to start rotating when the widget loads, and set the **Rotation Interval (seconds)** between 5 and 300. Combine this with [Present mode](#present-mode-tv-or-wall-display) for a wall display.

### Aggregation Mode Options (Build History Bar only)

When aggregation mode is detected (filter matches more than one lane), the **Build History Bar** widget editor shows a three-option selector:

| Option | Behaviour |
|---|---|
| **Aggregated** (default) | Builds are pooled into Σ 0, Σ 1, … run indices. Clicking a bar shows each sub-lane's contribution. |
| **Break aggregation** | Auto-discovers each sub-lane on every load and renders them as independent series — a special form of Multi-Lane that never hardcodes the lane list. New versions or parameter values appear automatically without re-saving. |
| **Single series** | All matched builds across all sub-lanes are flattened into one chronological series, one bar per actual build, sorted by start date. X-axis switches to **Start Date** automatically. Use this when you want a single continuous history view regardless of which sub-lane each build came from. |

The selector only appears when your filter matches more than one lane. For single-lane filters the widget always operates in single-lane mode and the selector is hidden.

:::tip[When to use Single series]
Choose **Single series** when you want to see "all staging builds, regardless of version, as one flat timeline" — for example, to spot overall quality trends without caring which version each build belongs to. Note that build numbers may collide across sub-lanes, so the X-axis defaults to Start Date.
:::

---

## Widget Types

### Build History Bar

Bar or line chart showing pass/fail/skip/triage counts across multiple builds over time.

**What it reads**: Up to N builds (configured via range) matching the product lane, plus all tests for each build. Falls back to build-level status counts if individual test data is unavailable.

**X-axis options**:
- **Build Number** — sequential build number
- **Start Date** — actual execution timestamp. Format is chosen automatically based on both the total number of builds and the time span they cover, so labels stay readable regardless of how dense the chart is:

  | Builds | Span | Format | Example |
  |---|---|---|---|
  | > 20 | any | `MMM dd` | `Jun 15` |
  | > 10 or span > 10 days | — | `MMM dd, yyyy` | `Jun 15, 2026` |
  | ≤ 10, span > 1 day | — | `MMM dd HH:mm` | `Jun 15 14:30` |
  | ≤ 10, same day | — | `MMM dd HH:mm:ss` | `Jun 15 14:30:45` |

  The hover tooltip always shows the full date with year and seconds regardless of the axis label format. In **Single series** mode every build must stay its own bar, so the axis always uses `MMM dd HH:mm` (or `MMM dd HH:mm:ss` when all builds fall within a day).

**Chart type toggle**: Switch between Bar and Line at runtime. Line mode plots pass rate (0–100%) per build. Bar mode stacks pass/fail/skip/triage/outage counts. This is the same widget — the toggle is available at runtime in the widget header.

**Product lane scenarios**:

| Scenario | Behaviour |
|---|---|
| **Single lane** | One series of bars/points, one per build. |
| **Aggregated lanes** | Each bar represents combined counts across all matched sub-lanes for that run index (Σ 0, Σ 1, …). Clicking a bar opens an overlay showing each sub-lane's contribution. Use the aggregation mode selector to switch to Break aggregation or Single series. |
| **Break aggregation** | Lanes auto-discovered on every load, rendered as independent series (special form of multi-lane). Lane list updates automatically as new versions appear. |
| **Single series** | All matched builds flattened into one chronological series sorted by start date, one bar per actual build. X-axis switches to Start Date automatically. |
| **Multi-lane** | Multiple independent series — one per manually configured lane. Grid view shows them side-by-side; single view shows one lane at a time. |
| **No product lane** | Widget shows empty — no builds to display. |

**Analytics**: When data is loaded, an Analytics overlay is available (magnifying-glass chart icon in the header). It shows *Trend Analytics* (Quality Trend, Build Frequency, Coverage Growth), a **Health Score** out of 100 (based on pass rates, consistency and build frequency; 85 and above is excellent, 70 to 84 good, 50 to 69 warning, below 50 poor), the **Worst Streak** and a **Quality Overview** of builds by status.

**Editor options**: X-axis (Build Number or Start Date), direction (Vertical or Horizontal), and *Show quarantined tests by default* (see [Quarantined tests in widgets](#quarantined-tests-in-widgets)). Click a bar to open that build in Launches in a new tab (in aggregated mode, a list of the sub-lane builds opens first).

---

### Status Pie Chart

Pie chart of test result distribution for the **latest build only**.

**What it reads**: Tests from the single most recent build matching the product lane filter.

**Two modes** (toggle in header):
- **Status view** — slices for Pass / Fail / Skip / Triaged (KI) / Outage
- **Triage view** — slices showing the breakdown by investigation cause (Defect, Flakiness, Environment Issue, etc.)

**Product lane scenarios**:

| Scenario | Behaviour |
|---|---|
| **Single lane** | Shows status distribution of the latest build in that lane |
| **Aggregated lanes** | Combines tests from the latest run of each matched sub-lane. Pie reflects the totals across all groups. |
| **Multi-lane** | Not applicable — Status Pie does not support multi-lane. Configure separate widgets per lane. |
| **No product lane** | Widget shows empty. |

**Triage view note**: Issue type colours come from your Settings → Issue types configuration (see [Issue Types](./administration.md#issue-types)). Up to 5 types are shown as individual slices; remaining types are grouped into "others". Use the toggle in the header to switch to **Triaged View** or back to **Status View**.

**Example.** The latest nightly has 120 failures. The Status view shows 120 red; the Triage view shows 60 Defect, 35 Environment Issue, 15 Flakiness and 10 untriaged, so you can see how much of the red is already understood (see [Triage](./test-analysis.md#triage)).

---

### Triaged Pie Chart

Identical to Status Pie Chart but opens on the **Triage view** by default — slices show the breakdown by investigation cause (Defect, Flakiness, Environment Issue, etc.) rather than run status. All product lane scenarios and behaviour are the same as Status Pie Chart.

---

### Summary Cards

A compact card grid showing key metrics. In the *Add widget* list they appear as three choices (**Summary Card - Status**, **Summary Card - Build**, **Summary Card - Triaged**) that set which card set the widget opens on. A single widget can display all three: switch between **Builds**, **Status** and **Triaged** at runtime using the selector at the top.

#### Build Summary
Counts and buckets all builds in the configured range by pass rate:

| Card | Pass rate of the build |
|---|---|
| 100% | 100% |
| 90–99% | 90% up to 99% |
| 80–89% | 80% up to 89% |
| 60–79% | 60% up to 79% |
| 40–59% | 40% up to 59% |
| below 40% | below 40% |

An **executed** card shows the number of builds and the average pass rate. A trend arrow (↑ / ↓) appears next to the average when the second half of the build range is more than 1 point above (or below) the first half.

**Example.** Over the last 25 nightly builds: 8 at 100%, 12 at 90–99%, 4 at 80–89%, 1 at below 40%. The average is 94% with an ↑, so quality is improving even though one night was a disaster.

#### Status Summary
Aggregates test counts across **all builds** in the range (not just the latest). Shows *executed*, *passed*, *failed*, *skipped*, *triaged* and *outaged*, with a rate on each. Also shows an *active* card (executed minus skipped and outaged tests) when it differs from the executed total.

#### Triaged Summary
Shows triage coverage across all builds in two groups. **Analysis Summary**: total analysed, *new triage* (first analysed in the current build) and *carried over* (matched from a previous triage, for example by [auto-triage](./auto-triage.md)). **Issue Breakdown**: one card per issue type, using your configured issue type colours.

**Product lane scenarios** (applies to all three card types):

| Scenario | Behaviour |
|---|---|
| **Single lane** | Metrics computed from builds in that lane over the configured range |
| **Aggregated lanes** | **Not supported** — Summary Card widgets are hidden from the widget type dropdown when your filter matches multiple lane combinations. Configure a single-lane product filter to use these widgets. |
| **No product lane** | Widget shows empty. |

---

### Heatmap

Colour-coded matrix: rows represent builds (newest at top), columns represent values of a relation dimension. Cell colour encodes pass rate — green (high) to red (low).

**What it reads**: N builds and all tests per build, then groups tests by the selected relation dimension (component, team, tag, or custom field).

**Configuration**:
- **Group By** — select which relation dimension to use as columns (configured in widget editor; can be changed at runtime via the selector in the widget header)
- **Build range** — how many builds (rows) to show

**Product lane scenarios**:

| Scenario | Behaviour |
|---|---|
| **Single lane** | One row per build, one column per relation value |
| **Aggregated lanes** | Each Σ index becomes a row; tests from all matched sub-lanes are pooled before grouping |
| **No product lane** | Widget shows empty. |

Clicking a cell opens a detail drawer listing the individual builds that contributed to that cell, with links to launch the test view for that specific build. A header button switches to a table view of the same numbers.

**Example.** Group by *component*: the `payments` column is red in the last three rows and green before that, so the regression started three builds ago and is limited to one component.

---

### Treemap

Hierarchical visualisation of test distribution across a relation dimension. Block size is proportional to test count; colour encodes pass rate.

**What it reads**: Tests from the latest build, grouped by the selected relation dimension.

**Product lane scenarios**:

| Scenario | Behaviour |
|---|---|
| **Single lane** | Tests from the latest build in that lane |
| **Aggregated lanes** | Tests from the latest run of each matched sub-lane, pooled together |
| **No product lane** | Widget shows empty. |

Clicking a block opens a **Group Analysis** drawer for that relation value; from it, a row or **View all** opens the Launches page filtered to that value. A header button switches to a table view.

---

### Relations Group By

Stacked bar chart grouping tests from the latest build by a relation dimension. Each bar represents one relation value; segments show pass/fail/skip/triage breakdown.

**Modes**:
- **Horizontal** bars
- **Vertical** bars
- **Table** — tabular view with pass rate column

Clicking a bar (or a table row) opens the same kind of group drawer as the Treemap.

**Multi-lane support**: Relations Group By supports **Multiple Product Lanes** (same as Build History Bar). Add extra product lanes in the widget editor to show side-by-side comparisons across lanes.

**Product lane scenarios**:

| Scenario | Behaviour |
|---|---|
| **Single lane** | Groups tests from the latest build |
| **Aggregated lanes** | Groups tests from the latest run across all matched sub-lanes |
| **Multi-lane** | Multiple independent series — one per configured lane |
| **No product lane** | Widget shows empty. |

---

### Test Analysis Table

Tabular analysis of test behaviour patterns across all builds in the configured range. It has two modes, switched in the widget:

- **Consistent Tests** — tests with the same result in every build, with sub-views **Consistently Failing**, **Consistently Passing** and **Consistently Skipped** (each shows its count).
- **Flaky Tests** — tests whose result changed between builds, split into **Frequently Failing** (failed in 10% or more of the builds) and **Occasionally Failing** (under 10%). Each row shows a status trace and the failure rate.

A search box filters by test name, and clicking a row opens the test detail.

**Example.** Open **Consistently Failing** to get the list of tests that failed in every build of the range: these are the broken tests, not the flaky ones. Open **Frequently Failing** under Flaky Tests to find tests at 40% to 60% that deserve [quarantine](./quarantine.md).

**Product lane scenarios**:

| Scenario | Behaviour |
|---|---|
| **Single lane** | Analyses tests across the configured build range for that lane |
| **Aggregated lanes** | **Not supported** — Test Analysis Table is hidden from the widget type dropdown when your filter matches multiple lane combinations. Configure a single-lane product filter to use this widget. |
| **No product lane** | Widget shows empty. |

The widget exports to PDF from its header; there is no CSV export in the widget.

---

### Top Tests Table

Ranked table surfacing the most impactful tests. Unlike most widgets, this widget queries an **analytics API** over a time window rather than a build range.

**Two modes** (toggle at runtime):

| Mode | Shows |
|---|---|
| **Top Failures** | Tests that failed most frequently; columns: fail count, last failed date |
| **Slowest Tests** | Tests with the longest average duration; columns: avg duration, max duration, run count |

**Time window options**: Last 7 days / Last 30 days (the default) / Last 90 days, chosen in the widget header at runtime. The table lists the top 20 tests.

**Example.** *Top Failures* over 7 days shows `login > SSO redirect` with 14 fails and "last failed yesterday": a fresh hotspot. *Slowest Tests* shows `report > export CSV` at 48 s average: a candidate for the [Speed insights](./insights.md#speed) "slower than before" check.

**Product lane scenarios**:

| Scenario | Behaviour |
|---|---|
| **Single lane** | Top tests within that product/type (and any optional filters) over the time window |
| **Aggregated lanes** | The widget remains available and queries the analytics API using the configured product/type filter. Because the analytics API is time-window based (not build-pipeline based), results reflect all data matching the product/type regardless of multi-lane configuration. |
| **No product lane** | Widget shows empty. |

---

### Trend Insights

Detects anomalous pass-rate drops across recent builds using Z-score analysis.

**What it reads**: Pass rates across the last N builds (default 20). Computes the mean and standard deviation of those pass rates and flags a build as an anomaly when its z-score is below **-1.5** (a pass rate more than 1.5 standard deviations under the mean). At least 3 builds are needed; with fewer, nothing is flagged.

**Example.** The last 20 nights ran between 94% and 98%, then one night ran 81%. That build is flagged, because a single bad night is not obvious in a bar chart that is mostly green.

**Overlays**:
- Pass rate timeline with anomaly markers
- Build duration trend — reveals if the suite is getting slower over time

**Product lane scenarios**:

| Scenario | Behaviour |
|---|---|
| **Single lane** | Trend analysis for that lane |
| **Aggregated lanes** | Trend computed from the aggregated pass rate across all matched sub-lanes |
| **No product lane** | Widget shows empty. |

---

### Section Divider

Visual separator that organises dashboard content into logical sections.

- Customisable title, colour, font size, and line style
- Enables jump-to-section navigation when multiple dividers are present
- Spans full dashboard width
- Does not fetch any data — no product lane configuration needed
- Has an optional description in the editor
- When a dashboard has dividers, a **Sections (N)** button appears in the header to jump to one

---

### Insights

Shows the numbers of one [Insights](./insights.md) area on a dashboard: Quarantine, Triage, Assignment, Speed, Overlap, or (with auto-heal available) Auto Heal signals or reruns. It shows the headline numbers and, for sources with a period, the trend underneath. Pick **Show**, **Period** (Week to 3 Months) and an optional **Product** and **Type** in the editor.

- It is **not** tied to a build lane. With no product or type of its own it follows the dashboard's lane if the dashboard has one, otherwise it covers every lane.
- A **More** link opens the same view on the Insights page.
- It does not appear in a [shared link](#sharing-and-collaboration) dashboard: a notice is shown instead, because insight data includes people's names.

**Example.** A "Quality health" dashboard with Insights widgets for Quarantine (Week), Assignment (Week) and Speed (Month) gives a manager the backlog trend in one screen without visiting three pages.

---

## Widget Configuration

Click **Add widget** to create a widget, or the **...** menu in a widget header (*Edit Widget*, *Duplicate Widget*, *Delete Widget*) to change one. The editor has a live preview on the right and these settings on the left:

| Setting | Description |
|---|---|
| **Widget type** and **name** | What the widget shows, and the label in its header |
| **Product Lane** | Which product lane the widget queries, with an **Apply Preset Product lanes** shortcut. Only shown in **Any product lane** dashboards — in One product lane dashboards, widgets inherit the dashboard-level filter and this panel is hidden. See [Product Lane Configuration](#product-lane-configuration) above. |
| **Basic Info options** | Build History Bar: X-axis, direction and aggregation mode. Treemap and Heatmap: **Group By** relation. Section Divider: description. Insights: Show, Period, Product, Type. |
| **Show quarantined tests by default** | See [Quarantined tests in widgets](#quarantined-tests-in-widgets) |
| **Multiple Product lanes** | Build History Bar and Relations Group By only (see [Multi-Lane Comparison](#multi-lane-comparison)) |
| **Relations** | Pre-filter tests by team, component, tag or custom field values before the widget processes them (Build History Bar, Treemap, Heatmap) |

The number of builds a widget reads comes from the product lane (most recent builds, 25 by default); Trend Insights reads the last 20 builds, and Top Tests Table reads a time window instead.

### Quarantined tests in widgets

Widgets that count tests (Status Pie, Triaged Pie, Summary Cards, Build History Bar, Treemap, Heatmap and Relations Group By) **hide [quarantined](./quarantine.md) tests by default**, the same default as the Launches page. The widget header shows a lock icon with the number of quarantined tests: click it to show or hide them at any time. To change the starting state, tick **Show quarantined tests by default** in the editor.

**Example.** The nightly pass rate shows 97.8% with quarantine hidden and 92.7% with it shown. Keep it hidden for a "release readiness" dashboard and show it on a "test health" dashboard.

---

## Multi-Lane Comparison

Widgets that support multi-lane (**Build History Bar** and **Relations Group By**) can compare data from multiple product lanes side-by-side:

1. Open the widget editor
2. Expand **Multiple Product Lanes**
3. Click **Add Product Lane** to add additional data sources — configure each with a different filter combination
4. Use arrow buttons to reorder lanes; edit or remove as needed

Use cases:
- **Cross-Browser** — Chrome, Firefox, Safari lanes side-by-side
- **Team Performance** — Frontend, Backend, QA team lanes
- **Environment** — Dev, Staging, Production comparison

The **Multiple Product Lanes** section only appears for widgets that support it.

---

## Sharing and Collaboration

| Feature | Description |
|---|---|
| **Public dashboards** | Visible to all logged-in users. Toggle with the share icon on the card (*Make public* / *Make private*). |
| **Private dashboards** | Only accessible to the creator |
| **Share externally (link)** | The link button (**Share externally** in the dashboard header) creates a link that anyone can open **without an account**. Needs the `dashboard_sharing` licence feature and the admin or operator role. **Copy link** to send it, **Revoke link** to stop it working. Insights widgets are not shown through it. |
| **Clone dashboards** | Create a copy of any dashboard (admin or operator), named "Clone of ..." |
| **URL sharing** | Direct links with embedded filter state — shareable and bookmarkable |
| **PDF Export** | **Export PDF** in the dashboard header exports the whole dashboard, and each widget's header exports that widget. Needs the `export` licence feature (a lock icon shows when it is missing). |
| **Present mode** | See [Present mode](#present-mode-tv-or-wall-display) |

### Present mode (TV or wall display)

Click **Present** to show the dashboard fullscreen for a TV. The header turns into a small control bar: choose **Refresh off**, or refresh **every 5, 30, 60 or 90 minutes** (the default is every 5), click the refresh icon to reload now, and **Exit** (or Esc) to leave. The time of the last refresh is shown. Layout editing is off while presenting.

---

## Layout Management

| Feature | Description |
|---|---|
| **Drag-and-drop** | Move widgets by dragging their header (the grid is 10 columns wide) |
| **Resize** | Drag the bottom-right corner |
| **Grid snapping** | Automatic alignment to grid |
| **Auto-save** | Layout changes save immediately |
| **Section Dividers** | Add Section Divider widgets to group related widgets and enable jump-to-section navigation |
| **Widget lock** | Widgets auto-lock (drag/resize disabled) while dashboard filters are active — clear filters to re-enable layout editing |
| **Who can edit** | Admins, and operators on dashboards they created. Other users see the layout read-only. |

---

Related: [Insights](./insights.md) for the numbers behind the Insights widget, [Quarantine](./quarantine.md) for what the lock icon hides, and the MCP tools in [AI Analysis](./ai-analysis.md#mcp-server), which do not cover dashboards.

Next: [Notifications →](./notifications.md)
