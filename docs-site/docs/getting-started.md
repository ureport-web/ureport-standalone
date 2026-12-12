---
sidebar_position: 3
title: Getting Started
description: Integrate UReport with Playwright, Jest, Pytest, Mocha, Cypress, or TestNG. Covers reporter install, config options, annotations, steps, and the Raw REST API.
---

# Getting Started

Learn the basics of UReport and how to integrate your test framework.

---

## What is UReport?

UReport is a test automation reporting platform that collects test results from any testing framework in one place. Your tests keep running in your own CI; a small reporter sends each run to UReport, which then gives you dashboards, failure triage, quarantine and more.

| Feature | Capabilities |
|---|---|
| **Analytics & Reporting** | Interactive [dashboards](./dashboards.md) with many widget types (build history, pie charts, heatmaps, top failing tests and more); historical trend analysis; test behavior analysis (flaky tests, new failures); [Insights](./insights.md) on quarantine, triage, assignment and test speed |
| **Test Investigation** | [Triage](./test-analysis.md#triage) with issue types and tracking numbers; similarity matching; [outages](./test-analysis.md#link-as-outage); [custom states](./test-analysis.md#custom-states) with a TTL; [Auto-Triage](./auto-triage.md); [AI root-cause analysis](./ai-analysis.md) |
| **Multiple Views** | List, Tree and Timeline views; advanced filtering; a test detail panel with steps and history; side-by-side build [comparison](./test-analysis.md#comparison) |
| **Administration** | Role-based permissions (admin, operator, viewer); per-lane settings; presets; CSV export on Launches and PDF export on dashboards; a REST API (see [Administration](./administration.md)) |

### How a test result gets into UReport

Every integration on this page does the same three things, which you can also do yourself with the [Raw API](#raw-api):

1. **Create a build** (`POST /api/build`) for one run of one [Product Lane](#product-lanes). Sending the same identity again returns the existing build instead of creating a duplicate.
2. **Submit tests** (`POST /api/test/multi`), in batches.
3. **Finalize the build** (`POST /api/build/status/calculate/{buildId}`), which totals the results and then starts everything that reacts to a finished build: [quarantine rules](./quarantine.md), [notifications](./notifications.md), [Auto-Triage](./auto-triage.md) and [Auto-Heal](./auto-heal.md).

Example: a nightly Playwright run for `checkout-service` (type `nightly-regression`) creates one build, uploads 400 tests in 8 batches of 50, and finalizes it. The build then appears under **Launches** and **Overview**.

---

## API Integration

Pick the reporter for your framework, use [JUnit XML Import](./junit-import.md) if your tool writes JUnit XML, or the [Raw API](#raw-api) for anything else. Every reporter needs the same four settings: the server URL, an API token, a `product` and a `type` (together they name the [Product Lane](#product-lanes), for example `checkout-service` + `nightly-regression`).

### Before you start: get an API token

1. Click the **Account** button in the navigation to open the **Account** page.
2. Open the **API token** tab and click **Generate token**.
3. Copy the token straight away. It is shown only once and cannot be retrieved later.

Each account has one token (see also [API Token](./installation.md#api-token) in the installation guide). Generating a new token replaces the old one, and **Revoke token** disables it immediately (every reporter using it stops working). Store the token as a CI secret, for example `UREPORT_API_TOKEN`.

*Example (GitHub Actions):* add `UREPORT_API_TOKEN` under **Settings → Secrets and variables → Actions**, then pass it to the test step:

```yaml
- name: Run tests
  run: npx playwright test
  env:
    UREPORT_SERVER_URL: https://ureport.example.com
    UREPORT_API_TOKEN: ${{ secrets.UREPORT_API_TOKEN }}
    BUILD_NUMBER: ${{ github.run_number }}
```

:::warning[The token needs write access]
Reporters create builds and tests, so the token's user must have the **operator** or **admin** role. A **viewer** token gets `403 You don't have permission to perform this action`. See [Administration](./administration.md#user-management) for roles. The account must also be active, otherwise the server answers `401 Invalid or expired API token`.
:::

### Playwright Reporter

#### Install

```bash
# npm
npm install --save-dev ureport-playwright-reporter

# yarn
yarn add --dev ureport-playwright-reporter
```

#### Minimal config

```typescript
// playwright.config.ts
import { defineConfig } from '@playwright/test';

export default defineConfig({
  reporter: [
    ['ureport-playwright-reporter', {
      serverUrl: process.env.UREPORT_SERVER_URL,
      apiToken:  process.env.UREPORT_API_TOKEN,
      product:   'MyProduct',
      type:      'E2E',
      buildNumber: process.env.BUILD_NUMBER,
    }],
  ],
});
```

:::info
Generate your API token under **Account → API token → Generate token** (see [Before you start](#before-you-start-get-an-api-token)).
:::

The reporter creates builds, uploads tests and finalizes the build for you when the run ends. With several Playwright projects (for example `chromium` and `webkit`), it creates **one build per project**, each with its own browser and device, so they appear as separate lanes under the same product and type.

#### Configuration options

| Option | Type | Required | Default | Description |
|---|---|---|---|---|
| `serverUrl` | string | Yes | — | Base URL of your UReport server (e.g. `https://ureport.example.com`) |
| `apiToken` | string | Yes | — | API token for authentication |
| `product` | string | Yes | — | Product name (e.g. `"WebPortal"`) |
| `type` | string | Yes | — | Test type / lane (e.g. `"E2E"`, `"UI"`, `"API"`) |
| `buildNumber` | string \| number | No | `Date.now()` | CI build number |
| `team` | string | No | — | Team responsible for the tests |
| `browser` | string | No | auto-detected per project | Browser used (e.g. `"Chrome"`, `"Firefox"`). When not set, it is derived from the Playwright project (`chromium` becomes `CHROME`, `webkit` becomes `SAFARI`, a `msedge` channel becomes `EDGE`) |
| `device` | string | No | auto-detected per project | Device type. When not set, mobile projects become `MOBILE-<MODEL>` and desktop projects with a user agent become `DESKTOP-<OS>` |
| `platform` | string | No | auto-detected | Operating system (e.g. `"Windows"`, `"macOS"`). The reporter fills it in when not set. Put the environment in `stage`, not here |
| `platform_version` | string | No | auto-detected | OS version (e.g. `"macOS-14"`) |
| `stage` | string | No | — | The environment the tests ran against (e.g. `"dev"`, `"staging"`, `"preprod"`, `"prod"`). Not the CI pipeline stage |
| `version` | string | No | — | Application version (e.g. `"1.2.3"`) |
| `batchSize` | number | No | 50 | Tests submitted per API call |
| `includeSteps` | boolean | No | true | Include test steps in submission |
| `includeScreenshots` | boolean | No | true | Attach screenshots to failed steps |
| `stepsOnFailOnly` | boolean | No | true | Only send step detail for failed/timedOut tests |
| `autoToken` | boolean | No | true | Auto-derive `failure.token` from first user-code frame in stack trace (format: `"path/to/file.spec.ts:line"`) |
| `saveRelations` | boolean | No | true | Save test relation records (tags, components, teams) after the run |
| `quickInfoAnnotations` | string[] | No | `[]` | Annotation types stored as quickInfo key/value pairs (execution-specific, never saved to relations) |
| `autoDetectPlatform` | boolean | No | true | Auto-detect OS platform and version. Set to `false` to suppress. |
| `environments` | Record\<string, unknown\> | No | auto-detected | Extra keys merged into the build's `environments` (e.g. `{ region: 'us-east-1' }`). Auto-detected values such as `baseURL` are kept unless you override them |
| `settings` | Record\<string, unknown\> | No | auto-detected | Extra keys merged into the build's `settings`. Auto-detected values such as timeout, retries and workers are kept unless you override them |
| `outputFile` | string | No | — | Write full submitted payload to a JSON file (useful for debugging) |
| `testTransform` | function | No | — | Per-test transform: return `name` to override display name and UID (the `ureport-uid` annotation takes precedence if set), return `relations` to inject custom key/value pairs into customs |
| `customParams` | Record\<string, string\> | No | — | Custom build parameters stored as `extras` in the build payload (e.g. `{ region: 'us-east-1' }`) |

#### Annotating tests

```typescript
// Stable UID (recommended)
test('user can log in', async ({ page }) => {
  test.info().annotations.push({ type: 'ureport-uid', description: 'auth-login-001' });
  // ... test steps
});
```

:::warning
Always set a `ureport-uid` annotation. Without it, the reporter falls back to the test title as the uid — which breaks tracking if you ever rename the test. See [uid vs name](#uid-vs-name).
:::

:::note
Tags can also come from `@word` tokens in the test title (for example `test('checkout @smoke', ...)`) and from Playwright's own `tag` option, in addition to `tags` annotations.
:::

```typescript
// Relations — components, teams, tags
test.info().annotations.push({ type: 'components', description: 'Auth' });
test.info().annotations.push({ type: 'teams',      description: 'Frontend' });
test.info().annotations.push({ type: 'tags',       description: 'smoke' });
```

:::note
`components` and `teams` are arrays — push multiple annotations of the same type to add multiple values. All other annotation types are treated as single string values.
:::

```typescript
// quickInfo — execution-specific metadata
// In playwright.config.ts: quickInfoAnnotations: ['env', 'run_url']

test.info().annotations.push({ type: 'env',     description: 'staging' });
test.info().annotations.push({ type: 'run_url', description: 'https://ci.example.com/runs/42' });
```

:::tip
Use `quickInfoAnnotations` for values that change every run (environment URLs, run IDs). These are stored on the test result but never saved to the test relation record, keeping your relation filters clean.
:::

#### Steps and attachments

Use Playwright's `test.info().attach()` API inside a `test.step()` to attach structured content. UReport reads the `contentType` and renders the appropriate format toggle in the Steps tab.

```typescript
// JSON body
test('login API returns token', async ({ request }) => {
  test.info().annotations.push({ type: 'ureport-uid', description: 'auth-login-api-001' });

  const response = await request.post('/api/login', {
    data: { username: 'alice', password: 'secret' },
  });

  await test.step('POST /api/login', async () => {
    await test.info().attach('response-body', {
      body: await response.text(),
      contentType: 'application/json',
    });
    expect(response.ok()).toBeTruthy();
  });
});
```

```typescript
// curl command
await test.step('POST /api/login', async () => {
  await test.info().attach('request-curl', {
    body: `curl -X POST https://api.example.com/api/login -H 'Content-Type: application/json' -d '{"username":"alice","password":"secret"}'`,
    contentType: 'text/x-curl',
  });
});
```

```typescript
// XML response
await test.step('Parse SOAP response', async () => {
  await test.info().attach('soap-response', {
    body: `<?xml version="1.0"?><root><status>OK</status></root>`,
    contentType: 'application/xml',
  });
});
```

```typescript
// Plain text
await test.step('Check log output', async () => {
  await test.info().attach('server-log', {
    body: 'INFO: user alice logged in at 2024-01-15T10:30:00Z',
    contentType: 'text/plain',
  });
});
```

Supported MIME types:

| `contentType` | UReport view formats |
|---|---|
| `application/json` | JSON, XML |
| `application/xml` / `text/xml` | XML |
| `text/x-curl` | curl, text |
| `text/plain` | text |

:::note
Only the first content attachment per step is captured. Screenshots and content attachments are independent — a single step can have both. Wrap your `attach()` calls inside `test.step()` for cleaner step-level context in UReport.
:::

---

### Jest Reporter

#### Install

```bash
# npm
npm install --save-dev ureport-jest-reporter

# yarn
yarn add --dev ureport-jest-reporter
```

#### Minimal config

```javascript
// jest.config.js
module.exports = {
  reporters: [
    'default',
    ['ureport-jest-reporter', {
      serverUrl: process.env.UREPORT_SERVER_URL,
      apiToken:  process.env.UREPORT_API_TOKEN,
      product:   'MyProduct',
      type:      'E2E',
      buildNumber: process.env.BUILD_NUMBER,
    }],
  ],
};
```

#### Configuration options

| Option | Type | Required | Default | Description |
|---|---|---|---|---|
| `serverUrl` | string | Yes | — | Base URL of your UReport server |
| `apiToken` | string | Yes | — | API token for authentication |
| `product` | string | Yes | — | Product name |
| `type` | string | Yes | — | Test type / lane (e.g. `"Unit"`, `"Integration"`) |
| `buildNumber` | string \| number | No | `Date.now()` | CI build number |
| `team` | string | No | — | Team responsible for the tests |
| `browser` | string | No | — | Browser used (if applicable) |
| `device` | string | No | — | Device type (if applicable) |
| `platform` | string | No | auto-detected | Operating system (e.g. `"linux"`, `"darwin"`). Filled in when not set; put the environment in `stage` |
| `platform_version` | string | No | auto-detected | OS version |
| `stage` | string | No | — | The environment the tests ran against (e.g. `"dev"`, `"staging"`, `"preprod"`, `"prod"`). Not the CI pipeline stage |
| `version` | string | No | — | Application version |
| `batchSize` | number | No | 50 | Tests submitted per API call |
| `saveRelations` | boolean | No | true | Save test relation records after the run |
| `autoDetectPlatform` | boolean | No | true | Auto-detect OS platform and version |
| `quickInfoAnnotations` | string[] | No | `[]` | Field names stored as quickInfo key/value pairs (execution-specific, never saved to relations) |
| `stepsOnFailOnly` | boolean | No | true | Only send step detail for failed tests |
| `customParams` | Record\<string, string\> | No | — | Custom build parameters stored as `extras` in the build payload (e.g. `{ region: 'us-east-1' }`) |
| `environments` | Record\<string, unknown\> | No | — | Free-form environment data stored on the build |
| `settings` | Record\<string, unknown\> | No | — | Free-form run settings stored on the build |
| `outputFile` | string | No | — | Write full submitted payload to a JSON file |

#### Annotating tests

```javascript
import { ureport } from 'ureport-jest-reporter';

// Stable UID (recommended)
test('user can log in', () => {
  ureport({ uid: 'auth-login-001' });
  // ... test assertions
});
```

:::warning
Always set a `uid`. Without it, the reporter falls back to the full test name as the uid — which breaks tracking if you ever rename the test. See [uid vs name](#uid-vs-name).
:::

```javascript
// Relations — components, teams, tags
test('checkout flow', () => {
  ureport({
    uid:        'checkout-flow-001',
    components: ['Checkout', 'Cart'],
    teams:      ['Frontend'],
    tags:       ['smoke', 'regression'],
  });
  // ... test assertions
});
```

:::note
Any extra fields beyond `uid`, `components`, `teams`, and `tags` are stored as custom relation fields. For example: `{ uid: 'TC-001', jira: 'PROJ-42', owner: 'alice' }`.

The `ureport()` helper uses Jest's `expect.getState()` for cross-process IPC — no custom `testEnvironment` required. Just import and call.

`ureport()` also accepts `steps`, `setup` and `teardown` arrays if you want step detail in the Steps tab. Jest has no native step API, so you build the step objects yourself.
:::

---

### Pytest Reporter

#### Install

```bash
pip install ureport-pytest-reporter
```

#### Minimal config

```ini
[pytest]
ureport_server_url  = https://your-ureport-url
ureport_api_token   = your-api-token
ureport_product     = MyProduct
ureport_type        = E2E
```

The plugin activates by itself when the four required settings are present, so no command-line flag is needed. If any of them is missing, the reporter stays inactive and does nothing (no error). Environment variables take priority over ini values, so CI can override a checked-in `pytest.ini`.

#### Configuration options

| ini option | Env variable | Required | Default | Description |
|---|---|---|---|---|
| `ureport_server_url` | `UREPORT_SERVER_URL` | Yes | — | Base URL of UReport server |
| `ureport_api_token` | `UREPORT_API_TOKEN` | Yes | — | API token for authentication |
| `ureport_product` | `UREPORT_PRODUCT` | Yes | — | Product name |
| `ureport_type` | `UREPORT_TYPE` | Yes | — | Test type / lane |
| `ureport_build_number` | `UREPORT_BUILD_NUMBER` | No | timestamp | CI build number |
| `ureport_team` | `UREPORT_TEAM` | No | — | Team name |
| `ureport_browser` | `UREPORT_BROWSER` | No | — | Browser (e.g. `"CHROME"`) |
| `ureport_device` | `UREPORT_DEVICE` | No | — | Device (e.g. `"DESKTOP-WINDOWS"`) |
| `ureport_platform` | `UREPORT_PLATFORM` | No | auto-detected | Operating system. Put the environment in `ureport_stage` |
| `ureport_platform_version` | `UREPORT_PLATFORM_VERSION` | No | auto-detected | OS version |
| `ureport_stage` | `UREPORT_STAGE` | No | — | The environment the tests ran against (dev, staging, preprod, prod) |
| `ureport_version` | `UREPORT_VERSION` | No | — | Application version |
| `ureport_batch_size` | — | No | 50 | Tests per API call |
| `ureport_include_steps` | — | No | true | Include step detail |
| `ureport_steps_on_fail_only` | — | No | false | Only send step detail for failed tests |
| `ureport_include_screenshots` | — | No | true | Embed screenshots as base64 |
| `ureport_save_relations` | — | No | true | Save test relation records after the run |
| `ureport_auto_detect_platform` | — | No | true | Auto-detect OS platform and version |
| `ureport_auto_token` | — | No | true | Auto-derive the failure token from the stack trace |
| `ureport_quick_info_markers` | — | No | — | Space-separated marker names stored as quickInfo key/value pairs |
| `ureport_custom_params` | `UREPORT_CUSTOM_PARAMS` | No | — | JSON object of custom build parameters stored as `extras` (e.g. `{"region": "us-east-1"}`) |
| `ureport_output_file` | — | No | — | Write payload to JSON file for debugging |

#### Annotating tests

```python
import pytest

# Stable UID (recommended)
@pytest.mark.ureport_uid("auth-login-001")
def test_user_can_log_in():
    ...
```

:::warning
Always set a `ureport_uid` marker. Without it, the reporter falls back to the test node id as the uid — which breaks tracking if you ever rename or move the test. See [uid vs name](#uid-vs-name).
:::

```python
# Relations — components, teams, tags
@pytest.mark.ureport_uid("checkout-flow-001")
@pytest.mark.ureport_components("Checkout", "Cart")
@pytest.mark.ureport_teams("Frontend")
@pytest.mark.ureport_tags("smoke", "regression")
def test_checkout_flow():
    ...
```

```python
# Native marks as auto-tags
@pytest.mark.smoke       # becomes @smoke tag automatically
@pytest.mark.regression  # becomes @regression tag automatically
def test_checkout_flow():
    ...
```

:::note
Native pytest marks without arguments are automatically captured as tags (built-in marks such as `skip` or `parametrize` are ignored). For example, `@pytest.mark.smoke` becomes the tag `@smoke` — no extra configuration needed. `@word` tokens in the test name are captured as tags too.
:::

```python
# quickInfo markers — execution-specific metadata
# pytest.ini:
# ureport_quick_info_markers = env run_url

@pytest.mark.env("staging")
@pytest.mark.run_url("https://ci.example.com/runs/42")
def test_checkout_flow():
    ...
```

:::tip
Use `ureport_quick_info_markers` for values that change every run (environments, run URLs). These are stored on the test result but never saved to the test relation record, keeping your relation filters clean.
:::

#### Steps and attachments

```python
import requests

def test_login_api(ureport):
    with ureport.step("POST /api/login"):
        ureport.attach("request-body",
            body=b'{"username":"alice","password":"secret"}',
            content_type="application/json")
        response = requests.post("/api/login",
            json={"username": "alice", "password": "secret"})
        ureport.attach("response-body",
            body=response.text.encode(),
            content_type="application/json")
        assert response.status_code == 200
```

Supported content types:

| `content_type` | UReport view formats |
|---|---|
| `application/json` | JSON, XML |
| `application/xml` / `text/xml` | XML |
| `text/x-curl` | curl, text |
| `text/plain` | text |

:::note
Steps nest arbitrarily — use nested `with ureport.step(...)` blocks for sub-steps. Steps recorded inside setup or teardown fixtures are automatically placed in the setup/teardown phase arrays.
:::

---

### Mocha / Cypress Reporter

#### Install

```bash
# npm
npm install --save-dev ureport-mocha-reporter

# yarn
yarn add --dev ureport-mocha-reporter
```

#### Minimal config

For **Mocha**, set the four required values as environment variables and name the reporter. Mocha turns an object `reporterOptions` in `.mocharc.js` into a string and loses every key, so do not put them there.

```bash
export UREPORT_SERVER_URL=https://ureport.example.com
export UREPORT_API_TOKEN=your-api-token
export UREPORT_PRODUCT=MyProduct
export UREPORT_TYPE=E2E
```

```javascript
// .mocharc.js
module.exports = {
  reporter: 'ureport-mocha-reporter',
};
```

You can also pass options on the command line as a string:

```bash
npx mocha --reporter ureport-mocha-reporter \
  --reporter-options "serverUrl=https://ureport.example.com,apiToken=xxx,product=MyProduct,type=E2E"
```

For **Cypress**, an object `reporterOptions` does work:

```javascript
// cypress.config.js
module.exports = {
  reporter: 'ureport-mocha-reporter',
  reporterOptions: {
    serverUrl: process.env.UREPORT_SERVER_URL,
    apiToken:  process.env.UREPORT_API_TOKEN,
    product:   'MyProduct',
    type:      'E2E',
    buildNumber: process.env.BUILD_NUMBER,
  },
};
```

#### Configuration options

| Option | Type | Required | Default | Description |
|---|---|---|---|---|
| `serverUrl` | string | Yes | — | Base URL of your UReport server |
| `apiToken` | string | Yes | — | API token for authentication |
| `product` | string | Yes | — | Product name |
| `type` | string | Yes | — | Test type / lane (e.g. `"E2E"`, `"Integration"`) |
| `buildNumber` | string \| number | No | `Date.now()` | CI build number |
| `team` | string | No | — | Team responsible for the tests |
| `browser` | string | No | — | Browser used (if applicable) |
| `device` | string | No | — | Device type (if applicable) |
| `platform` | string | No | auto-detected | Operating system. Put the environment in `stage` |
| `platform_version` | string | No | auto-detected | OS version |
| `stage` | string | No | — | The environment the tests ran against (dev, staging, preprod, prod) |
| `version` | string | No | — | Application version |
| `batchSize` | number | No | 50 | Tests submitted per API call |
| `saveRelations` | boolean | No | true | Save test relation records after the run |
| `autoDetectPlatform` | boolean | No | true | Auto-detect OS platform and version |
| `quickInfoAnnotations` | string[] | No | `[]` | Annotation names stored as quickInfo key/value pairs |
| `stepsOnFailOnly` | boolean | No | true | Only send step detail for failed tests |
| `customParams` | Record\<string, string\> | No | — | Custom build parameters stored as `extras` |
| `outputFile` | string | No | — | Write full submitted payload to a JSON file |

#### Annotating tests

```javascript
const { ureport } = require('ureport-mocha-reporter');

// Stable UID + relations
it('user can log in', function() {
  ureport({
    uid:        'auth-login-001',
    components: ['Auth'],
    teams:      ['Frontend'],
    tags:       ['smoke'],
  });
  // ... assertions
});
```

:::warning
Always set a `uid`. Without it the reporter uses the full test title as the uid — which breaks tracking if you rename the test. See [uid vs name](#uid-vs-name).
:::

:::note
`ureport()` cannot be called from browser-side Cypress test code. In Cypress, put tags in the test title instead (for example `it('login flow @smoke', ...)`). Tags can also come from `@word` tokens in Mocha titles.
:::

---

### TestNG Reporter

#### Install

```xml
<!-- Maven (pom.xml) -->
<dependency>
  <groupId>io.github.ureport-web</groupId>
  <artifactId>ureport-testng-reporter</artifactId>
  <version>2.0.0</version>
  <scope>test</scope>
</dependency>
```

```kotlin
// Gradle (Kotlin DSL)
testImplementation("io.github.ureport-web:ureport-testng-reporter:2.0.0")
```

#### Minimal config

Register the listener and set system properties in Maven Surefire:

```xml
<plugin>
  <groupId>org.apache.maven.plugins</groupId>
  <artifactId>maven-surefire-plugin</artifactId>
  <configuration>
    <properties>
      <property>
        <name>listener</name>
        <value>io.ureport.testng.UReportListener</value>
      </property>
    </properties>
    <systemPropertyVariables>
      <ureport.serverUrl>${env.UREPORT_SERVER_URL}</ureport.serverUrl>
      <ureport.apiToken>${env.UREPORT_API_TOKEN}</ureport.apiToken>
      <ureport.product>MyProduct</ureport.product>
      <ureport.type>E2E</ureport.type>
    </systemPropertyVariables>
  </configuration>
</plugin>
```

#### Configuration options

Set these as system properties (`-Dureport.xxx`, or `systemPropertyVariables` as above) or in a `ureport.properties` file in the working directory. A system property wins over the file. The reporter does not read environment variables by itself; that is why the Surefire example passes `${env.UREPORT_SERVER_URL}` into a system property.

| System property | Required | Default | Description |
|---|---|---|---|
| `ureport.serverUrl` | Yes | — | Base URL of your UReport server |
| `ureport.apiToken` | Yes | — | API token for authentication |
| `ureport.product` | Yes | — | Product name |
| `ureport.type` | Yes | — | Test type / lane |
| `ureport.buildNumber` | No | timestamp | CI build number |
| `ureport.team` | No | — | Team name |
| `ureport.browser` | No | — | Browser (e.g. `"Chrome"`) |
| `ureport.device` | No | — | Device label |
| `ureport.platform` | No | auto-detected | OS name (from the JVM) |
| `ureport.platform_version` | No | auto-detected | OS version (from the JVM) |
| `ureport.autoDetectPlatform` | No | true | Auto-fill platform and version when not set |
| `ureport.stage` | No | — | Environment stage |
| `ureport.version` | No | — | Application version |
| `ureport.batchSize` | No | 50 | Tests submitted per API call |
| `ureport.includeSteps` | No | true | Include setup, body and teardown steps |
| `ureport.stepsOnFailOnly` | No | true | Only send step detail for failed tests |
| `ureport.saveRelations` | No | true | Save test relation records after the run |
| `ureport.customParams` | No | — | JSON object of custom build parameters stored as `extras`, e.g. `{"region":"us-east-1"}` |
| `ureport.outputFile` | No | — | Write the payload to a JSON file for debugging |

#### Annotating tests

```java
import io.ureport.testng.UReport;

// Stable UID + relations
@UReport(uid = "auth-login-001", components = "Auth", teams = "Frontend", tags = "smoke")
@Test
public void userCanLogIn() {
    // ... assertions
}
```

:::warning
Always set a `uid`. Without it the reporter uses `fully.qualified.ClassName#methodName` as the uid — which breaks tracking if you rename the class or method. See [uid vs name](#uid-vs-name).
:::

`tags` are merged with the test's TestNG groups. Use `UReportSteps.step("Open product page", () -> { ... })` to record named steps; `@BeforeMethod` and `@AfterMethod` results are captured as setup and teardown steps. A method that fails and then passes in the same run is reported as `RERUN_PASS` with `is_rerun: true`.

---

### Raw API

Use the Raw API when you have a custom framework or language not covered by the official reporters.

#### Authentication

**API Token (recommended for CI/CD)**

Generate a personal API token under **Account → API token → Generate token** (see [Before you start](#before-you-start-get-an-api-token)). Pass it in every request:

```
Authorization: Bearer YOUR_API_TOKEN
```

```bash
curl -X POST https://your-ureport-url/api/build \
  -H "Authorization: Bearer YOUR_API_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"product":"MyApp","type":"E2E","build":123}'
```

**Session cookie (alternative)**

Login via `POST /api/login` with username and password. The response returns a `connect.sid` cookie — pass it in subsequent requests. Useful for interactive scripts or testing from a browser.

:::caution[Logging in ends your other sessions]
A password login signs the same user out everywhere else. Do not use it in CI jobs that share a user with people, or with the token you use for reporting; use the API token instead.
:::

---

#### Step 1 — Create a Build Session

`POST /api/build`

The combination of `product` and `type` (plus any optional fields such as `stage` or `browser`) names your [Product Lane](#product-lanes), the fundamental organizing unit in UReport.

**Choosing lane fields.** Each thing you want to see as a separate lane is one field. Put the **environment** in `stage` (`dev`, `staging`, `preprod`, `prod`), the **operating system** in `platform` (the reporter fills it in), the client in `browser` and `device`, and anything else in `extras`. Give pull request runs and release checks their own lane (for example `stage` = `dev` for a pull request run) so they do not mix into your nightly numbers. Avoid `stage` as a value (`stage` = `stage` is hard to read), and do not confuse it with a pipeline stage in your CI tool. If you put the environment in `platform` instead, set it on every run: when it is missing the reporter fills in the operating system, and a run from a laptop and a run from CI land in different lanes.

Creating a build is idempotent. If a build already exists with the same `product`, `type`, `build` number, `version`, `team`, `browser`, `device`, `platform`, `platform_version`, `stage`, `extras` and archive flag, the server updates and returns that build instead of creating a second one. This is what lets several parallel CI jobs report into the same build. A different value in any of those fields creates a new build (and so a new lane).

Required role: **operator** or **admin**.

**Build payload fields**

| Field | Required | Description |
|---|---|---|
| `product` | Yes | The application or system being tested (e.g. `"WebPortal"`, `"PaymentService"`) |
| `type` | Yes | The category of testing (e.g. `"UI"`, `"API"`, `"E2E"`, `"Unit"`) |
| `build` | Yes | A **numeric** build number from your CI/CD pipeline (e.g. Jenkins build number, GitHub Actions run number). A non-numeric value is rejected |
| `team` | No | Team responsible for the tests |
| `browser` | No | Browser used. The value must contain one of: Chrome, Firefox, Safari, Edge, Opera, Electron, Chromium, Internet Explorer (or IE), case-insensitive. Other values are rejected |
| `version` | No | Application version (e.g. `"1.2.3"`, `"v2.0-beta"`) |
| `stage` | No | The environment the tests ran against (e.g. `"dev"`, `"staging"`, `"preprod"`, `"prod"`). Not the CI pipeline stage |
| `device` | No | Device type (e.g. `"Desktop"`, `"Mobile"`, `"Tablet"`) |
| `platform` | No | Operating system (e.g. `"Windows"`, `"macOS"`, `"Linux"`). Reporters fill it in when not set; put the environment in `stage` |
| `platform_version` | No | OS version (e.g. `"Windows-11"`, `"macOS-13"`, `"Ubuntu-22.04"`) |
| `start_time` | No | Build start timestamp in ISO 8601 format |
| `end_time` | No | Build end timestamp in ISO 8601 format |
| `owner` | No | Owner or initiator of the build |
| `environments` | No | Free-form object for environment data (base URLs, regions, DB info, etc.) |
| `settings` | No | Free-form object for test run configuration (flags, timeouts, params, etc.) |
| `extras` | No | Free-form key/value string pairs for custom build metadata (e.g. `{ "region": "us-east-1", "triggered_by": "schedule" }`). Use `customParams` in the Playwright reporter config to populate this field. |
| `is_archive` | No | Set to `true` to archive — archived builds are hidden from default views, excluded from analytics and Insights, and skipped by quarantine evaluation. An archived build is a separate build from a non-archived one with the same number |

```json
// Required fields
{
  "product": "MyApplication",
  "type": "E2E",
  "build": 123
}
```

```json
// Full request with optional metadata
{
  "product": "ECommerce",
  "type": "API",
  "build": 456,
  "team": "Backend",
  "browser": "Chrome",
  "version": "v2.1.0",
  "stage": "Production",
  "device": "Desktop",
  "platform": "Linux",
  "platform_version": "Ubuntu-20.04",
  "start_time": "2024-01-15T10:30:00Z",
  "owner": "jenkins-pipeline",
  "environments": {
    "baseUrl": "https://api.example.com",
    "region": "us-west-2"
  },
  "settings": {
    "parallelWorkers": 4,
    "retryOnFailure": true
  }
}
```

```json
// Response
{
  "_id": "65abc123def456789",
  "product": "ECommerce",
  "type": "API",
  "build": 456,
  "start_time": "2026-03-12T18:19:36.564Z"
}
```

:::note
Save the returned `_id` — you'll need it to submit test results.
:::

---

#### Step 2 — Submit Test Results

`POST /api/test/multi`

Max 100 tests per call (more returns `400`) — batch multiple calls for larger suites. The response reports `provided` and `saved`; if they differ, some tests failed validation (for example an unknown `status`), so check the payload. Required role: **operator** or **admin**.

**Test payload fields**

| Field | Required | Description |
|---|---|---|
| `build` | Yes | The `_id` returned from the build creation step |
| `uid` | Yes | Stable unique identifier for tracking the test across builds. Must never change, even if the test name is updated. |
| `name` | Yes | Display name shown in UReport UI. Use dot notation (`package.class.method`) for proper tree view hierarchy. |
| `status` | Yes | Test result status — see [Test Statuses](#test-statuses) |
| `start_time` | No | Test start timestamp in ISO 8601 format |
| `end_time` | No | Test end timestamp in ISO 8601 format |
| `is_rerun` | No | Boolean — `true` if this is a retry of a previously failed test |
| `failure` | No | Object with `error_message`, `stack_trace`, and `token` for failed tests |
| `info` | No | Free-form object. Special keys: `file`, `path`, `description`, `duration`, `components`, `teams`, `tags`, `quickInfo` (an array of `{ "key", "value" }` pairs for per-run metadata). Other keys are kept on the test result. To make them filterable relations, also save a [test relation](#saving-test-relations) |
| `setup` / `body` / `teardown` | No | Arrays of test steps with `status`, `detail`, `timestamp`, and optional `attachment: { screenshot, type }`. They show in the **Steps** tab of the [test detail panel](./test-analysis.md#steps-tab) |

```json
// Single test (minimal)
{
  "tests": [
    {
      "build": "65abc123def456789",
      "uid": "login-test-valid-credentials",
      "name": "com.myapp.LoginTest.testValidCredentials",
      "status": "PASS"
    }
  ]
}
```

```json
// Multiple tests with full details
{
  "tests": [
    {
      "build": "65abc123def456789",
      "uid": "login-test-001",
      "name": "com.myapp.LoginTest.testValidCredentials",
      "status": "PASS",
      "start_time": "2024-01-15T10:30:00Z",
      "end_time": "2024-01-15T10:30:05Z",
      "info": {
        "file": "tests/auth/login.spec.ts",
        "path": "tests/auth",
        "description": "Verify valid login credentials",
        "duration": "5000ms"
      }
    },
    {
      "build": "65abc123def456789",
      "uid": "login-test-002",
      "name": "com.myapp.LoginTest.testInvalidCredentials",
      "status": "FAIL",
      "start_time": "2024-01-15T10:30:10Z",
      "end_time": "2024-01-15T10:30:15Z",
      "failure": {
        "error_message": "Expected login to fail but succeeded",
        "stack_trace": "AssertionError at LoginTest.java:45..."
      },
      "is_rerun": false
    }
  ]
}
```

```json
// Test with steps and screenshots
{
  "tests": [
    {
      "build": "65abc123def456789",
      "uid": "login-flow-001",
      "name": "LoginFlowTest",
      "status": "FAIL",
      "setup": [
        {
          "timestamp": "2024-01-15T10:30:00Z",
          "status": "PASS",
          "detail": "Navigate to login page",
          "attachment": {
            "screenshot": "iVBORw0KGgoAAAANSUhEUgAAAAUA...",
            "type": "base64"
          }
        }
      ],
      "body": [
        { "status": "PASS", "detail": "Enter username" },
        {
          "status": "FAIL",
          "detail": "Click login button",
          "attachment": {
            "screenshot": "iVBORw0KGgoAAAANSUhEUgAAAAUA...",
            "type": "base64"
          }
        }
      ],
      "teardown": [
        { "status": "PASS", "detail": "Close browser" }
      ]
    }
  ]
}
```

```json
// Test with relations in info
{
  "tests": [
    {
      "build": "65abc123def456789",
      "uid": "checkout-001",
      "name": "CheckoutTest.testPaymentFlow",
      "status": "PASS",
      "info": {
        "file": "tests/checkout/payment.spec.ts",
        "path": "tests/checkout",
        "components": ["Checkout", "Payment"],
        "teams": ["E-Commerce"],
        "tags": ["smoke", "critical"],
        "priority": "P1",
        "feature": "Payment Processing"
      }
    }
  ]
}
```

:::warning
Do not pass `components`, `teams`, or `tags` as top-level test fields — the Test model has no such fields and they will be silently ignored. Pass them inside `info`.
:::

##### Saving test relations

The official reporters also call `POST /api/test_relation` once per unique `uid` after the run. The Test Relations page and the relation filters read these records, not the `info` on each result, so with the Raw API send them yourself:

```json
POST /api/test_relation
{
  "uid": "checkout-001",
  "product": "ECommerce",
  "type": "E2E",
  "file": "tests/checkout/payment.spec.ts",
  "components": [{ "name": "Checkout" }, { "name": "Payment" }],
  "teams": [{ "name": "E-Commerce" }],
  "tags": [{ "name": "smoke" }],
  "customs": { "priority": "P1", "feature": "Payment Processing" }
}
```

The call is an upsert on `uid` + `product` + `type`, so repeating it each run is safe. See [Test Relations](./test-analysis.md#test-relations) and [relation filters](./administration.md#relations-filters).

---

#### Step 3 — Finalize Build Status

`POST /api/build/status/calculate/{buildId}`

Call this when your entire test session finishes. It recalculates the build status (pass/fail/skip counts) based on all tests currently stored, including handling rerun tests correctly. `RERUN_PASS` counts as a pass, `RERUN_FAIL` as a fail and `RERUN_SKIP` as a skip. Requires the **operator** or **admin** role.

Finalizing is also the trigger for everything that reacts to a finished build: [quarantine](./quarantine.md) rules are evaluated, and [notifications](./notifications.md), [Auto-Triage](./auto-triage.md) and [Auto-Heal](./auto-heal.md) run. Skip this call and none of them fire. Passing `"is_update_build_status": false` only returns the counts without saving them or triggering anything.

```
POST /api/build/status/calculate/65abc123def456789

{
  "is_update_build_status": true
}
```

```json
// Response
{
  "status": {
    "pass": 45,
    "fail": 3,
    "skip": 2,
    "total": 50
  },
  "end_time": "2024-01-15T10:35:00.000Z"
}
```

:::tip
Unlike manually setting status via `PUT /api/build/status/{buildId}`, this endpoint automatically calculates correct counts from all tests in the build. It groups tests by uid, uses the status of the latest run (by `start_time`) for each test, then aggregates the totals. Sending a retry with the same `uid` therefore replaces the earlier result in the totals.
:::

---

#### uid vs name

Both fields are required but serve different purposes:

| Aspect | `uid` | `name` |
|---|---|---|
| Purpose | Test identity for tracking | Display label for users |
| Visibility | Internal (used by UReport) | Shown in UI (test list, tree view, reports) |
| Stability | Must **never** change | Can be updated anytime |
| Used for | Behavior analysis, flaky detection, historical trends, cross-build comparison; also the key for [triage](./test-analysis.md#triage), [quarantine](./quarantine.md) and [assignment](./assignment.md) | Tree view hierarchy, search, readability |
| Format | Short, stable ID (e.g. `"TC-1234"`) | Descriptive (e.g. `"com.myapp.LoginTest.testValidCredentials"`) |

```
// Build 100 - Original test
{ "uid": "TC-1234", "name": "testLogin" }

// Build 150 - Name improved for clarity
{ "uid": "TC-1234", "name": "LoginTest.testValidCredentials" }

// Build 200 - Name updated to follow new convention
{ "uid": "TC-1234", "name": "com.myapp.auth.LoginTest.testValidCredentials" }

// UReport tracks all 3 as the SAME test because uid is unchanged
```

---

#### Test Statuses

| Status | Description | When to use |
|---|---|---|
| `PASS` | Test executed successfully | Assertions passed without errors |
| `FAIL` | Test failed | Assertion errors or exceptions occurred |
| `SKIP` | Test was skipped | Ignored or conditionally skipped |
| `WARNING` | Non-fatal issue detected | Test technically passed but flagged. Shown in the build totals as its own `warning` count |
| `RERUN_PASS` | Rerun passed | Test passed after being retried |
| `RERUN_FAIL` | Rerun failed | Raw API only |
| `RERUN_SKIP` | Rerun skipped | Raw API only |

:::note
Status values are case-insensitive (`pass` is stored as `PASS`); anything outside this list is rejected. To track retries: set `is_rerun: true` on the test payload. For a test that passed on retry, use `RERUN_PASS`. For a test that failed or was skipped again on retry, use `FAIL` / `SKIP` with `is_rerun: true` — `RERUN_FAIL` and `RERUN_SKIP` are accepted by the raw API but are not used by the official reporters.
:::

---

## Product Lanes

Product Lanes are the fundamental organizing principle in UReport. A lane is one stream of builds that you want to compare run after run, for example "checkout-service, nightly-regression, Staging, Chrome". Lanes define how test executions are grouped, filtered, and analyzed.

Every build belongs to a Product Lane, which determines:

- How tests are grouped in [dashboards](./dashboards.md) and widgets
- What data appears in comparisons and trends
- How filtering and search operations work
- Which tests are included in analytics

You never create a lane by hand. A lane appears on the **Product Lanes** page (and on **Overview** and **Launches**) as soon as a build with that combination of fields is reported. Lanes with a run in the last 6 months are listed first; older ("dormant") lanes load on request. From a lane you can open its builds, and **Save as preset** stores a selection of lanes so you can reload it later (see [Presets](./administration.md#presets)).

### Product Lane fields

**Mandatory**

| Field | Description |
|---|---|
| `product` | The application or system being tested (e.g. `"checkout-service"`, `"WebPortal"`) |
| `type` | The category of testing (e.g. `"UI"`, `"API"`, `"E2E"`, `"nightly-regression"`) |

**Optional (enhance filtering)**

| Field | Description |
|---|---|
| `team` | Team responsible (e.g. `"Frontend"`, `"Backend"`) |
| `browser` | Browser used (e.g. `"Chrome"`, `"Firefox"`, `"Safari"`) |
| `version` | Application version (e.g. `"1.2.3"`, `"v2.0-beta"`) |
| `stage` | The environment the tests ran against (e.g. `"dev"`, `"staging"`, `"preprod"`, `"prod"`) |
| `device` | Device type (e.g. `"Desktop"`, `"Mobile"`, `"Tablet"`) |
| `platform` | Operating system (e.g. `"Windows"`, `"macOS"`, `"Linux"`). Not the environment |
| `platform_version` | OS version (e.g. `"Windows-11"`, `"macOS-13"`) |

**Custom metadata**

| Field | Description |
|---|---|
| `extras` | Free-form `Record<string, string>` for custom build metadata (e.g. `{ "region": "us-east-1" }`). Populated automatically when using `customParams` in the reporter config. Different `extras` make a different lane, just like the optional fields above |

### Why Product and Type matter

`product` + `type` is the base that most data is stored under. The optional fields then split that base into separate lanes.

- **Investigation scope** — [triaged](./test-analysis.md#triage) issues are stored per `uid` for a product and type, so a triage made in one build applies to later builds of that product and type
- **Test relations** — components, teams, tags and custom relation fields are saved per `uid`, product and type, and the filters that use them are set up under [Administration](./administration.md#relations-filters)
- **Settings, quarantine and Auto-Heal** — [Product Lane Settings](./administration.md#product-lane-settings) (issue types, relation filters, custom states) are kept per product and type. [Quarantine](./quarantine.md#scope--filter) and [Auto-Heal](./auto-heal.md) rules can be narrowed to specific lanes with a scope (team, browser, stage and so on); [Auto-Triage](./auto-triage.md) settings are kept per product and type
- **Analytics** — build history, pass rate calculations, and behavior analysis (flaky, new failures) are calculated for the lane you select

:::warning
Choose your `product` and `type` values carefully before sending data. Changing them later will create a new Product Lane, and historical data won't be connected. Adding an optional field such as `stage` to a build that did not have it before also starts a new lane.
:::

### Examples

```bash
# Basic Product Lane
POST /api/build
{ "product": "checkout-service", "type": "API", "build": 1 }

# With environment
POST /api/build
{ "product": "checkout-service", "type": "UI", "stage": "Staging", "browser": "Chrome", "build": 2 }

# Full setup
POST /api/build
{
  "product": "checkout-service",
  "type": "E2E",
  "team": "QA",
  "browser": "Chrome",
  "version": "v2.1.0",
  "stage": "Production",
  "device": "Desktop",
  "platform": "Windows",
  "platform_version": "Windows-11",
  "build": 3
}
```

:::tip
Start simple with just Product + Type. Add more fields as your testing needs grow.
:::

---

## After your first run

1. Open **Overview** or **Launches** and find your lane. Overview shows lanes with a run today or yesterday (switch to 7 days for more).
2. Open a build to see tests in List, Tree or Timeline view, and click a failed test for its error, steps and history ([Test Analysis](./test-analysis.md)).
3. Triage a failure so the team knows its cause, or [assign](./assignment.md) it to a person. See [Life of a Failing Test](./failure-lifecycle.md) for how these fit together.
4. Build a [dashboard](./dashboards.md) for the lanes you care about, and set up [quarantine](./quarantine.md) rules and [notifications](./notifications.md) when you have a few runs of history.
5. Ask an AI assistant about your results through the [MCP server](./ai-analysis.md#mcp-server).

:::tip[Nothing showing up?]
Check, in order: the token's user is an operator or admin; `product` and `type` are set; you called finalize (or the reporter finished without errors); and you are looking at the right lane. See [Troubleshooting](./troubleshooting.md).
:::

---

Next: [Test Analysis →](./test-analysis.md)
