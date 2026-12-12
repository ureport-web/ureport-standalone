# The numbers behind the Speed insights, from plain run rows. Pure: the service reads, this counts.
#
# A run is one test result in one build. Its duration is end_time - start_time (a test has no duration field),
# and a run with a missing time, or a duration of 0 or less, is not measured. The service passes only PASS, FAIL
# and RERUN_PASS runs with is_rerun false, from builds that are not archived.
#
# A run row: { uid, name, product, type, buildStart, ms, weight, period }  buildStart is a time on the day of the
# run (the build start for an exact run, the start of the viewer's day for a histogram row), period is
# 'current' or 'previous' when the database already placed it.

{ bucketValues } = require('./insights_math')

# Durations can come as exact runs, or as a histogram the database built so that the runs themselves never
# leave it: a row { uid, product, type, buildStart, ms, weight } stands for `weight` runs of about `ms`.
# The histogram groups durations in steps of 5% (bin = floor(ln(d) / ln(1.05)), `ms` the middle of the bin), so
# with it the median, the p90 and the ratios are approximate, within about 5%. A row with no weight is one exact
# run. Medians and p90 are weighted nearest-rank, and the regression rule below counts runs by weight.
BIN_RATIO = 1.05
LN_BIN_RATIO = Math.log(BIN_RATIO)
# The middle of a bin, in ms, from its number
binMidpointMs = (bin) -> Math.pow(BIN_RATIO, bin + 0.5)
weightOf = (r) -> if r.weight > 0 then r.weight else 1
totalWeight = (list) -> list.reduce(((n, x) -> n + x.w), 0)
# Nearest rank over { ms, w } entries; null when there are none
wpercentile = (list, p) ->
  return null unless list.length
  sorted = list.slice().sort (a, b) -> a.ms - b.ms
  rank = Math.max(1, Math.ceil(p / 100 * totalWeight(sorted)))
  cum = 0
  for x in sorted
    cum += x.w
    return Math.round(x.ms) if cum >= rank
  Math.round(sorted[sorted.length - 1].ms)

# Test speed thresholds in ms, the same as src/app/shared/utils/test-speed.utils.ts in the UI (which has slow up
# to 5s / 120s and very slow above; here those two are one "slow"): fast below the first, medium up to and
# including the second, slow above it.
API_THRESHOLDS = { fast: 1000, medium: 3000 }
UI_THRESHOLDS = { fast: 30000, medium: 60000 }

# A test is flagged slower when its median is this many times the baseline, and at least this much slower
REGRESSION_RATIO = 1.5
REGRESSION_MIN_DIFF_MS = 1000
REGRESSION_MIN_RUNS = 3

# Same decision as TestSpeedUtils.getTestType: a type naming UI, WEB or BROWSER is UI, one naming API, REST or
# SERVICE is API, and anything else (or none) is API, the stricter thresholds
isUiType = (type) -> t = String(type or '').toUpperCase(); /UI|WEB|BROWSER/.test(t)
thresholdsFor = (type) -> if isUiType(type) then UI_THRESHOLDS else API_THRESHOLDS
speedOf = (medianMs, type) ->
  t = thresholdsFor(type)
  if medianMs < t.fast then 'fast' else if medianMs <= t.medium then 'medium' else 'slow'

testKey = (r) -> "#{r.product or ''}\u0000#{r.type or ''}\u0000#{r.uid or ''}"
laneKey = (r) -> "#{r.product or ''}\u0000#{r.type or ''}"
tOf = (d) -> new Date(d).getTime()
measured = (r) -> Number.isFinite(r.ms) and r.ms > 0 and r.buildStart?
round2 = (n) -> Math.round(n * 100) / 100

# Per test: { uid, name, product, type, durations: [], baseline: [] }. The name is the one of the newest run.
groupTests = (cur, prev) ->
  tests = {}
  slot = (r) -> tests[testKey(r)] ?= { uid: r.uid, name: r.name, product: r.product or '', type: r.type or '', newest: 0, durations: [], baseline: [] }
  for r in cur
    t = slot(r)
    t.durations.push { ms: r.ms, w: weightOf(r) }
    if tOf(r.buildStart) >= t.newest
      t.newest = tOf(r.buildStart)
      t.name = r.name or t.name
  slot(r).baseline.push { ms: r.ms, w: weightOf(r) } for r in prev
  v for k, v of tests when v.durations.length

# The regression of one test against its baseline, or null when it is not one
regressionOf = (t) ->
  currentRuns = totalWeight(t.durations)
  return null unless currentRuns >= REGRESSION_MIN_RUNS and totalWeight(t.baseline) >= REGRESSION_MIN_RUNS
  currentMs = wpercentile(t.durations, 50)
  baselineMs = wpercentile(t.baseline, 50)
  return null unless baselineMs > 0
  ratio = currentMs / baselineMs
  return null unless ratio >= REGRESSION_RATIO and currentMs - baselineMs >= REGRESSION_MIN_DIFF_MS
  { uid: t.uid, name: t.name, product: t.product, type: t.type, baselineMs: baselineMs, currentMs: currentMs, ratio: round2(ratio), runs: currentRuns }

summarize = (cur, prev) ->
  tests = groupTests(cur, prev)
  durations = ({ ms: r.ms, w: weightOf(r) } for r in cur)
  bySpeed = { fast: 0, medium: 0, slow: 0 }
  bySpeed[speedOf(wpercentile(t.durations, 50), t.type)]++ for t in tests
  regressions = (x for x in (regressionOf(t) for t in tests) when x)
  { tests: tests, durations: durations, bySpeed: bySpeed, regressions: regressions }

# runs  every measured run of the period and of the period before it (the baseline), whatever the lane
# opts  { since, until, tzOffsetMin, product, type, listLimit }
# The baseline period is as long as the period and ends where it starts. product and type narrow everything
# except `byLane`, which keeps every lane to compare.
computeSpeedInsights = (runs, opts) ->
  since = opts.since
  untilDate = opts.until
  listLimit = opts.listLimit or 20
  length = untilDate.getTime() - since.getTime()
  prevSince = since.getTime() - length
  inLane = (r) -> (not opts.product or r.product is opts.product) and (not opts.type or r.type is opts.type)
  good = runs.filter measured
  # a row from the database says which period it is in (`period`), since its runs were counted by their own
  # start time and `buildStart` is only the start of their day; a row without one is placed by buildStart
  isCurrent = (r) -> if r.period then r.period is 'current' else (t = tOf(r.buildStart); t >= since.getTime() and t <= untilDate.getTime())
  isPrevious = (r) -> if r.period then r.period is 'previous' else (t = tOf(r.buildStart); t >= prevSince and t < since.getTime())
  curAll = good.filter isCurrent
  prevAll = good.filter isPrevious
  cur = curAll.filter inLane
  prev = prevAll.filter inLane

  main = summarize(cur, prev)
  series = bucketValues(cur.map((r) -> { date: r.buildStart, value: { ms: r.ms, w: weightOf(r) } }), { since: since, until: untilDate, tzOffsetMin: opts.tzOffsetMin or 0 })

  # every lane, whatever the filter
  lanes = {}
  laneSlot = (r) -> lanes[laneKey(r)] ?= { product: r.product or '', type: r.type or '', cur: [], prev: [] }
  laneSlot(r).cur.push r for r in curAll
  laneSlot(r).prev.push r for r in prevAll
  byLane = for k, l of lanes
    s = summarize(l.cur, l.prev)
    { product: l.product, type: l.type, testsMeasured: s.tests.length, medianMs: wpercentile(s.durations, 50), p90Ms: wpercentile(s.durations, 90), slowCount: s.bySpeed.slow, slowerCount: s.regressions.length }
  byLane = byLane.filter (l) -> l.testsMeasured > 0
  byLane.sort (a, b) -> ((b.testsMeasured) - (a.testsMeasured)) or a.product.localeCompare(b.product) or a.type.localeCompare(b.type)

  regressions = main.regressions.slice().sort (a, b) -> (b.ratio - a.ratio) or (b.currentMs - a.currentMs) or a.uid.localeCompare(b.uid)
  slowest = main.tests
    .map((t) -> { uid: t.uid, name: t.name, product: t.product, type: t.type, medianMs: wpercentile(t.durations, 50), p90Ms: wpercentile(t.durations, 90), runs: totalWeight(t.durations) })
    .sort((a, b) -> (b.medianMs - a.medianMs) or a.uid.localeCompare(b.uid))

  {
    runsMeasured: totalWeight(main.durations)
    testsMeasured: main.tests.length
    medianMs: wpercentile(main.durations, 50)
    p90Ms: wpercentile(main.durations, 90)
    slowerCount: main.regressions.length
    bySpeed: main.bySpeed
    series: {
      granularity: series.granularity
      buckets: series.buckets.map (b) -> { start: b.start, runs: totalWeight(b.values), medianMs: wpercentile(b.values, 50), p90Ms: wpercentile(b.values, 90) }
    }
    byLane: byLane
    regressions: regressions.slice(0, listLimit)
    slowest: slowest.slice(0, listLimit)
  }

module.exports = { computeSpeedInsights, speedOf, regressionOf, thresholdsFor, binMidpointMs, LN_BIN_RATIO }
