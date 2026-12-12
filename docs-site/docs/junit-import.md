---
sidebar_position: 4
title: JUnit XML Import
description: Send test results to UReport from any tool that writes JUnit XML (Maven, Gradle, pytest, Go, .NET, Robot and more) with one HTTP call, without an official reporter.
---

# JUnit XML Import

Maven, Gradle, pytest, Go, .NET, Robot Framework and many other tools can write their results as **JUnit XML**. One call to UReport turns those files into a build, so a framework without an [official reporter](./getting-started.md) can still use dashboards, triage, quarantine and everything else.

```bash
curl -X POST "$UREPORT/api/build/import/junit" \
  -H "Authorization: Bearer $UREPORT_TOKEN" \
  -F product=Billing -F type=Regression -F build=981 -F stage=nightly \
  -F "file=@target/surefire-reports/TEST-InvoiceTest.xml"
```

The call finds or creates the build for that [Product Lane](./getting-started.md#product-lanes) and build number (the same way the reporters do), saves the tests, and closes the build. It answers with the counts:

```json
{
  "build": { "_id": "6650...", "product": "Billing", "type": "Regression", "build": 981, "stage": "nightly" },
  "files": 1,
  "tests": { "saved": 1840, "skipped_invalid": 0 },
  "duplicate_uids": [],
  "status": { "total": 1840, "pass": 1822, "fail": 11, "skip": 7 }
}
```

The response does not list the failing tests, so a run with thousands of failures stays small. Open the build in UReport to see them.

## From the UI

Operators and admins can also upload files by hand: open **Launches** and click **Import results**. Choose the XML files, fill in product, type and build number, and import. **More options** has the other lane fields, extras, the test id template and the close option. The dialog shows the counts when it is done, and the new build appears in the list. It calls the same endpoint, so the limits below apply.

## Request

`POST /api/build/import/junit`, `multipart/form-data`. Use an [API token](./getting-started.md#before-you-start-get-an-api-token) of a user who can create builds (admin or operator).

| Field | Required | Notes |
|---|---|---|
| `file` | yes | One or more XML files. Repeat the field to send several files into the same build. |
| `product`, `type` | yes | Name the Product Lane. |
| `build` | yes | The build number from your CI. Sending the same lane and number again adds to the same build. |
| `version`, `team`, `browser`, `device`, `platform`, `platform_version`, `stage` | no | Optional lane fields, as for the reporters. |
| `extras` | no | A JSON object as a string. Part of the lane identity, as for the reporters. |
| `uid_template` | no | How the test id is built. Default `{classname}.{name}`. See below. |
| `close` | no | Default `true`: calculate the status and close the build after saving, which also starts [quarantine rules](./quarantine.md), [notifications](./notifications.md) and the other things that react to a finished build. Send `false` to close it yourself later. |

### Several files

Maven Surefire and Gradle write one file per test class, so a real project has many files. Send them all in one call:

```bash
curl -X POST "$UREPORT/api/build/import/junit" \
  -H "Authorization: Bearer $UREPORT_TOKEN" \
  -F product=Billing -F type=Regression -F build=$BUILD_NUMBER \
  $(for f in target/surefire-reports/TEST-*.xml; do echo -F "file=@$f"; done)
```

### Limits

| Limit | Value |
|---|---|
| One file | 20 MB |
| Files per call | 1000 |
| One call in total | 100 MB |

Above these the call answers `413`. A passing test takes a few hundred bytes of XML, so 20 MB holds tens of thousands of tests. The size to watch is `system-out`: a test that prints a lot makes a big file. UReport keeps at most 10 KB of it per test.

## Test ids (`uid_template`)

UReport follows a test through history, triage and quarantine by its **uid**. The default is `{classname}.{name}`, for example `com.acme.InvoiceTest.totalIncludesTax`. Placeholders you can use: `{name}`, `{classname}` and `{suite}` (the name of the test suite that holds the test case).

```bash
-F "uid_template={suite} > {name}"
```

:::warning[Keep the template fixed]
Changing the template later changes every uid. History, quarantine and triage then start over for that product and type. Choose it once.
:::

Some tools already put the class name inside `name` (.NET and Jest do). When the name already starts with the class name, the default does not repeat it.

If two test cases end up with the same uid (for example the template is `{name}` and two classes both have `totalIncludesTax`), both are saved, the worst result counts for the build so a pass cannot hide a failure, and the response lists them in `duplicate_uids` so you can add `{classname}`.

## What is imported

| JUnit XML | In UReport |
|---|---|
| `<testcase>` without a child element | passed |
| `<failure>` or `<error>` | failed. The `message` attribute (or the first line of the text) becomes the failure message, the element text becomes the stack trace. |
| `<skipped>` | skipped |
| `time`, suite `timestamp` | start and end time. Without a timestamp the import time is used. |
| `<system-out>`, `<system-err>`, `<properties>`, `classname` | stored with the test, trimmed |
| Surefire `<flakyFailure>`, `<flakyError>`, `<rerunFailure>`, `<rerunError>` | retry attempts (see below) |

Both `<testsuites>` and a bare `<testsuite>` as the root element work, and suites can be nested.

### Retries (Maven Surefire)

With `rerunFailingTestsCount`, Surefire writes the failed attempts of a test that later passed as `<flakyFailure>` or `<flakyError>`, and the extra runs of a test that kept failing as `<rerunFailure>` or `<rerunError>`. UReport saves them as retries: the first attempt as a failure, the later attempts as reruns. A test that failed and then passed on retry counts as passed, and shows up under [Recovered by retry](./insights.md) in the flaky insights.

Other tools' retry formats are not understood in this version. Their retried tests appear as normal results.

### What you do not get

JUnit XML has no steps, screenshots, setup or teardown, so imported tests have a simpler detail page than tests sent by an official reporter. A reporter is still the better choice where one exists.

## Examples by tool

**Maven / Gradle.** Surefire writes `target/surefire-reports/TEST-*.xml`, Gradle writes `build/test-results/test/*.xml`. Use the several-files call above.

**pytest.**

```bash
pytest --junitxml=report.xml
curl -X POST "$UREPORT/api/build/import/junit" -H "Authorization: Bearer $UREPORT_TOKEN" \
  -F product=Billing -F type=API -F build=$BUILD_NUMBER -F "file=@report.xml"
```

**Go** (with [gotestsum](https://github.com/gotestyourself/gotestsum)).

```bash
gotestsum --junitfile report.xml ./...
```

**.NET** (with the JunitXml.TestLogger package).

```bash
dotnet test --logger "junit;LogFilePath=report.xml"
```

Run the upload even when the tests fail, because failing runs are the ones you want to see. In a shell script put the call after the test command and ignore its exit code (`pytest ... ; true`), or use your CI's "always run" option.

## Errors

| Status | Meaning |
|---|---|
| `400` | `Product is mandatory`, `Type is mandatory`, `Build is mandatory`; no file; `file 2 is not valid JUnit XML: ...` (the number is the position of the file); a bad `extras` or `uid_template`; no test cases in the files. Nothing is saved. |
| `403` | The token's user cannot create builds (viewer). |
| `413` | A file, the file count or the whole upload is over the limits above. |

A file with a `DOCTYPE` or `ENTITY` declaration is refused. JUnit files do not use them, and refusing them rules out XML entity attacks.
