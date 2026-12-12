# Flaky candidates: tests that keep switching between pass and fail. Pure: the service reads, this counts.
#
# A run row: { uid, name, product, type, buildStart, startTime, pass }  pass is true for a pass, false for a fail
# (the service sends PASS, FAIL and RERUN_PASS runs with is_rerun false, RERUN_PASS read as a pass).
# A flip is a change between pass and fail from one run of the same test (uid in a product and type) to the
# next, runs ordered by the start of their build, then by their own start time.
#
# Retry-recovered: a build where a test failed its first attempt and passed on a retry. The build is green, so the
# runs above (first attempts only) show a fail. The service counts those builds per test and passes them in
# (opts.retryRecovered); without it nothing here changes.

MIN_RUNS = 5
MIN_FLIPS = 2
MAX_FAIL_RATE = 0.9
MIN_RECOVERED_LISTED = 2
round3 = (n) -> Math.round(n * 1000) / 1000
tOf = (d) -> if d then new Date(d).getTime() else 0
testKey = (r) -> "#{r.product or ''}\u0000#{r.type or ''}\u0000#{r.uid or ''}"

# runs  the runs of the period; opts { listLimit } default 50
# quarantinedKeys  optional { "<product>\0<type>\0<uid>": true } of tests in quarantine now (flagged, not dropped)
# retryRecovered  optional { "<product>\0<type>\0<uid>": builds } the builds where the test failed and passed on a retry.
#   When given, each candidate gets retryRecovered, and recoveredByRetry lists the tests with 2 or more such builds
#   that are not candidates (a test that fails its first attempt in every build is not a flip candidate).
computeFlakyInsights = (runs, opts = {}) ->
  listLimit = opts.listLimit or 50
  quarantined = opts.quarantinedKeys or {}
  tests = {}
  (tests[testKey(r)] ?= []).push r for r in runs

  recovered = opts.retryRecovered
  considered = 0
  candidates = []
  listedKeys = {}
  for key, list of tests when list.length >= MIN_RUNS
    considered++
    list.sort (a, b) -> (tOf(a.buildStart) - tOf(b.buildStart)) or (tOf(a.startTime) - tOf(b.startTime))
    flips = 0
    flips++ for i in [1...list.length] when list[i].pass isnt list[i - 1].pass
    failed = list.filter (r) -> not r.pass
    failures = failed.length
    failRate = failures / list.length
    continue unless flips >= MIN_FLIPS and failures >= 1 and failRate < MAX_FAIL_RATE
    last = list[list.length - 1]
    lastFailed = failed[failed.length - 1]
    candidates.push {
      uid: last.uid, name: last.name, product: last.product or '', type: last.type or ''
      runs: list.length, failures: failures, flips: flips
      flipRate: round3(flips / (list.length - 1)), failRate: round3(failRate)
      lastFailedAt: lastFailed.startTime or lastFailed.buildStart or null
      quarantined: quarantined[key] is true
    }
    listedKeys[key] = true
    candidates[candidates.length - 1].retryRecovered = recovered[key] or 0 if recovered
  candidates.sort (a, b) -> (b.flips - a.flips) or (b.flipRate - a.flipRate) or a.uid.localeCompare(b.uid)
  result = { testsConsidered: considered, flakyCount: candidates.length, candidates: candidates.slice(0, listLimit) }
  if recovered
    only = []
    for key, builds of recovered when builds >= MIN_RECOVERED_LISTED and not listedKeys[key]
      [product, type, uid] = key.split('\u0000')
      only.push { uid: uid, name: uid, product: product, type: type, retryRecovered: builds, quarantined: quarantined[key] is true }
    only.sort (a, b) -> (b.retryRecovered - a.retryRecovered) or a.uid.localeCompare(b.uid)
    result.recoveredCount = only.length
    result.recoveredByRetry = only.slice(0, listLimit)
  result

module.exports = { computeFlakyInsights, testKey }
