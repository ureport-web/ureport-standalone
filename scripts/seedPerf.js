"use strict";

require("coffee-script/register");

// Always the "seed" environment for config resolution, like seedDemo.js. The
// actual database comes from DBHost when set (containers), otherwise config/seed.json.
process.env.NODE_ENV = "seed";

const mongoose = require("mongoose");
const config = require("config");

const Build = require("../src/models/build");
const Test = require("../src/models/test");
const TestRelation = require("../src/models/test_relation");

/**
 * Opt-in performance dataset. NOT part of seedDemo / the E2E reseed and never run
 * automatically — it only creates (or drops) the isolated "Perf Sandbox / big"
 * lane, so it can be seeded on demand and left next to the gold data.
 *
 *   node scripts/seedPerf.js                       # 5000 tests x 20 builds
 *   node scripts/seedPerf.js --tests 2000 --builds 5
 *   node scripts/seedPerf.js --drop                # remove the perf lane again
 *   node scripts/seedPerf.js --allow-remote        # inside the E2E container
 *
 * The lane is one product/type ("Perf Sandbox" / "big") with stage=CI,
 * platform=linux, platform_version=22.04 — the same tuple shape the E2E suite
 * uses for its lanes. A share of the tests is FAIL/SKIP in every build so the
 * list has all the row types to render.
 */

const PRODUCT = "Perf Sandbox";
const TYPE = "big";
const STAGE = "CI";
const PLATFORM = "linux";
const PLATFORM_VERSION = "22.04";

function argNumber(name, fallback) {
  const i = process.argv.indexOf(name);
  if (i === -1) return fallback;
  const v = parseInt(process.argv[i + 1], 10);
  if (!Number.isFinite(v) || v <= 0) {
    console.error(`${name} needs a positive integer`);
    process.exit(1);
  }
  return v;
}

const TESTS = argNumber("--tests", 5000);
const BUILDS = argNumber("--builds", 20);
const DAYS = argNumber("--days", 30);
const DROP = process.argv.includes("--drop");

function isLocalHost(uri) {
  const m = /^mongodb(?:\+srv)?:\/\/(?:[^@/]*@)?([^/?]+)/.exec(uri);
  if (!m) return false;
  return m[1].split(",").every((h) => /^(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$/.test(h));
}
const maskCredentials = (uri) => uri.replace(/(:\/\/[^:/@]+:)[^@]+@/, "$1***@");

const pad = (n, width) => String(n).padStart(width, "0");
const uidFor = (i) => `perf/module-${pad(Math.floor(i / 100), 2)}/test-${pad(i, 5)}`;
const nameFor = (i) => `Perf test ${pad(i, 5)}`;
const moduleFor = (i) => `perf-module-${pad(Math.floor(i / 100), 2)}`;

const FAIL_MESSAGES = [
  "Expected status code 200 but received 500",
  "Timed out waiting for the response (5000 ms)",
  "AssertionError: expected 42 to deeply equal 43",
  'Element not found: [data-testid="submit-button"]',
  "Connection reset by peer while reading the response body",
];

/** Deterministic so a re-seed produces the same row mix. */
function statusFor(i) {
  if (i % 41 === 7) return "FAIL";
  if (i % 97 === 13) return "SKIP";
  return "PASS";
}

function makeTestDoc(buildId, i, buildNum, start) {
  const uid = uidFor(i);
  const name = nameFor(i);
  const status = statusFor(i);
  const isFail = status === "FAIL";
  const durationMs = 300 + (i % 50) * 40;
  const msg = FAIL_MESSAGES[i % FAIL_MESSAGES.length];
  const doc = {
    uid,
    build: buildId,
    name,
    status,
    start_time: start,
    end_time: new Date(start.getTime() + durationMs),
    info: {
      description: `Checks ${name.toLowerCase()}`,
      path: "perf",
      file: `${uid}.spec.js`,
      quickInfo: [
        { key: "Suite", value: moduleFor(i) },
        { key: "Build", value: `#${buildNum}` },
      ],
    },
    setup: [{ detail: "Prepare fixture", status: "PASS" }],
    body: [{ detail: "Run scenario", status: isFail ? "FAIL" : status === "SKIP" ? "SKIP" : "PASS" }],
    teardown: [{ detail: "Clean up", status: "PASS" }],
  };
  if (isFail) {
    doc.failure = {
      error_message: msg,
      stack_trace: `Error: ${msg}\n    at runTest (${uid}.spec.js:10:5)`,
    };
  }
  return doc;
}

async function dropPerf() {
  const ids = await Build.find({ product: PRODUCT, type: TYPE }).distinct("_id");
  await Test.deleteMany({ build: { $in: ids } });
  await Build.deleteMany({ product: PRODUCT, type: TYPE });
  await TestRelation.deleteMany({ product: PRODUCT, type: TYPE });
  console.log(`Dropped ${ids.length} perf build(s), their tests and test relations (${PRODUCT}/${TYPE}).`);
}

async function main() {
  const dbHost = process.env.DBHost || config.DBHost;
  if (!dbHost) {
    console.error("DBHost is not set.");
    process.exit(1);
  }
  if (!isLocalHost(dbHost) && !process.argv.includes("--allow-remote")) {
    console.error(`\nRefusing to seed a non-local database: ${maskCredentials(dbHost)}`);
    console.error("Pass --allow-remote if you really mean it.");
    process.exit(1);
  }

  console.log(`\nPerf seed — ${TESTS} tests x ${BUILDS} builds = ${TESTS * BUILDS} test rows`);
  console.log(`  DB:  ${maskCredentials(dbHost)}`);
  console.log(`  Lane: ${PRODUCT}/${TYPE} stage=${STAGE} platform=${PLATFORM} ${PLATFORM_VERSION}`);

  await mongoose.connect(dbHost, { useNewUrlParser: true, useUnifiedTopology: true });
  mongoose.set("useFindAndModify", false);
  mongoose.set("useCreateIndex", true);

  if (DROP) {
    await dropPerf();
    return;
  }

  const started = Date.now();

  // Idempotent: wipe only the perf lane, never the demo data.
  await dropPerf();

  const relations = [];
  for (let i = 0; i < TESTS; i++) {
    relations.push({
      uid: uidFor(i),
      product: PRODUCT,
      type: TYPE,
      components: [moduleFor(i)],
      teams: ["perf"],
      tags: ["perf"],
    });
  }
  await TestRelation.insertMany(relations);
  console.log(`  ✓ ${relations.length} test relations`);

  const now = Date.now();
  const dayMs = 24 * 60 * 60 * 1000;
  const span = DAYS * dayMs;
  const step = BUILDS > 1 ? span / (BUILDS - 1) : 0;

  const CHUNK = 2000;
  for (let bi = 0; bi < BUILDS; bi++) {
    const buildNum = bi + 1;
    const buildStart = new Date(now - (BUILDS - 1 - bi) * step);
    const buildEnd = new Date(buildStart.getTime() + 20 * 60 * 1000);
    let pass = 0;
    let fail = 0;
    let skip = 0;
    for (let i = 0; i < TESTS; i++) {
      const st = statusFor(i);
      if (st === "PASS") pass++;
      else if (st === "FAIL") fail++;
      else skip++;
    }
    const buildDoc = await Build.create({
      product: PRODUCT,
      type: TYPE,
      build: buildNum,
      stage: STAGE,
      platform: PLATFORM,
      platform_version: PLATFORM_VERSION,
      start_time: buildStart,
      end_time: buildEnd,
      status: { total: TESTS, pass, fail, skip, warning: 0 },
    });

    for (let from = 0; from < TESTS; from += CHUNK) {
      const docs = [];
      for (let i = from; i < Math.min(TESTS, from + CHUNK); i++) {
        // Spread the tests across the build window so durations look realistic.
        const testStart = new Date(buildStart.getTime() + ((i * 7) % 600) * 1000);
        docs.push(makeTestDoc(buildDoc._id, i, buildNum, testStart));
      }
      await Test.insertMany(docs);
    }
    if (bi === 0 || (bi + 1) % 5 === 0 || bi === BUILDS - 1) {
      console.log(`  ✓ build ${buildNum}/${BUILDS} — ${started ? ((Date.now() - started) / 1000).toFixed(1) : "?"}s elapsed`);
    }
  }

  console.log(
    `\nDone: ${BUILDS} builds, ${TESTS} tests per build (${BUILDS * TESTS} rows) in ${((Date.now() - started) / 1000).toFixed(1)}s.`,
  );
}

main()
  .catch((err) => {
    console.error(err);
    process.exitCode = 1;
  })
  .finally(async () => {
    await mongoose.disconnect();
    process.exit(process.exitCode || 0);
  });
