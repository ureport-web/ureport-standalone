# Pass-rate scorecard math for the MCP statistics tools: Toronto-time day / week buckets, quarantine split,
# rates with or without skips, and roll-up of cycles into days or weeks. Pure logic, no DB, no HTTP.
#
# Quarantine rule: the quarantine list as it is NOW (active records, matched on product + type + lane scope),
# the same list the UI hides by default. It is not the list as it was when the run happened.

TIMEZONE = 'America/Toronto'
SCOPE_FIELDS = ['version', 'team', 'browser', 'device', 'platform', 'platform_version', 'stage']

COUNTING_RULES =
  quarantine: 'Tests in the quarantine list as it is now (active records of the lane), the same list the UI hides by default. Not the list as it was at run time.'
  rerun: 'A test counts once per run by its newest result; a rerun that passes counts as a pass.'
  warning: 'WARNING results are in total and in neither pass nor fail.'
  did_not_run: 'A lane with no tests is marked did_not_run and left out of every total.'

INCOMPLETE_RULE = 'Cycles where fewer than 90% of the lanes of the fullest cycle ran (a run still in progress, a lone-lane rerun) are left out of every number and listed in skipped_incomplete_cycles. The 90% is measured against the cycles read, not against the preset definition.'

ANALYSIS_RULE = 'Failing tests are those whose newest result in the run is a fail. A failing test is analyzed when it has an investigation (by a person or an automatic triage, failed_auto_triaged counts the automatic ones); assigned is not analyzed. Failing tests that are quarantined are left out. Quarantine and investigations are read as they are now. failed_unanalyzed_distinct counts a test that fails in several runs once.'

round1 = (n) -> Math.round(n * 10) / 10

# ── Toronto time ─────────────────────────────────────────────────────────────

partsFormat = new Intl.DateTimeFormat('en-US', {
  timeZone: TIMEZONE, hourCycle: 'h23',
  year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit'
})

torontoParts = (date) ->
  out = {}
  partsFormat.formatToParts(date).forEach((p) -> out[p.type] = parseInt(p.value, 10) if p.type isnt 'literal')
  out

# minutes Toronto is ahead of UTC at this instant (negative: -300 winter, -240 summer)
offsetMinutes = (date) ->
  p = torontoParts(date)
  asUtc = Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second)
  Math.round((asUtc - Math.floor(date.getTime() / 1000) * 1000) / 60000)

# the instant when the Toronto calendar day y-m-d starts
torontoMidnight = (y, m, d) ->
  guess = Date.UTC(y, m - 1, d)
  off1 = offsetMinutes(new Date(guess))
  t = guess - off1 * 60000
  off2 = offsetMinutes(new Date(t))
  if off2 isnt off1 then t = guess - off2 * 60000
  new Date(t)

DATE_ONLY = /^(\d{4})-(\d{2})-(\d{2})$/

# from / to of the statistics tools. A date (2026-10-25) is a Toronto calendar day: `from` is the start of
# that day, `to` is the END of that day (returned as the start of the next day, an exclusive bound).
# A full ISO time with an offset is used as given.
parseBound = (label, value, isTo) ->
  m = DATE_ONLY.exec(value)
  if m
    y = parseInt(m[1], 10)
    mo = parseInt(m[2], 10)
    d = parseInt(m[3], 10)
    check = new Date(Date.UTC(y, mo - 1, d))
    if check.getUTCFullYear() isnt y or check.getUTCMonth() isnt mo - 1 or check.getUTCDate() isnt d
      throw new Error("#{label} is not a valid date: #{value}")
    if isTo then d += 1
    return torontoMidnight(y, mo, d)
  date = new Date(value)
  if isNaN(date.getTime()) then throw new Error("#{label} is not a valid date (YYYY-MM-DD) or ISO 8601 time: #{value}")
  date

# 2026-10-25 in Toronto time
dayKey = (date) ->
  p = torontoParts(date)
  pad = (n) -> if n < 10 then '0' + n else '' + n
  "#{p.year}-#{pad(p.month)}-#{pad(p.day)}"

# the Sunday that starts the Sun–Sat week of this Toronto day (YYYY-MM-DD)
weekKey = (date) ->
  m = DATE_ONLY.exec(dayKey(date))
  ms = Date.UTC(parseInt(m[1], 10), parseInt(m[2], 10) - 1, parseInt(m[3], 10))
  sunday = new Date(ms - new Date(ms).getUTCDay() * 86400000)
  sunday.toISOString().slice(0, 10)

# the last day of the Sun–Sat week that starts on this Sunday
weekEndKey = (sundayKey) ->
  new Date(Date.parse(sundayKey + 'T00:00:00Z') + 6 * 86400000).toISOString().slice(0, 10)

# Did this time fall in the window { since, before } (since inclusive, before exclusive, either may be null)?
startedInRange = (time, range) ->
  if not range then return true
  t = new Date(time).getTime()
  if range.since and t < range.since.getTime() then return false
  if range.before and t >= range.before.getTime() then return false
  true

# Splits cycles (newest first, each with lanes) into complete ones and runs that stopped early.
# A cycle is incomplete when fewer lanes ran than `ratio` of the fullest cycle in the list (default 90%), so one
# missing lane of a long list is not enough to drop a night but a partial or lone-lane run is.
# Lanes with no tests (did_not_run) do not count as ran. Resolves { complete, skipped, expected }.
splitIncomplete = (cycles, ratio = 0.9) ->
  ran = (c) -> (c.lanes or []).filter((l) -> not l.did_not_run).length
  maxLanes = Math.max(0, cycles.map(ran)...)
  expected = Math.ceil(maxLanes * ratio)
  complete = []
  skipped = []
  cycles.forEach((c) ->
    if ran(c) >= expected then complete.push(c)
    else skipped.push({ build_number: c.build_number, start_time: c.start_time, lanes: ran(c), expected: expected })
  )
  { complete: complete, skipped: skipped, expected: expected }

# ── quarantine ───────────────────────────────────────────────────────────────

# Does this quarantine record apply to the lane of this build? A blank scope field places no restriction.
# Same rule as the UI quarantine query. `build` needs product, type, the scope fields and extras_key.
quarantineAppliesToBuild = (record, build) ->
  if record.product isnt build.product or record.type isnt build.type then return false
  scope = record.scope or {}
  for f in SCOPE_FIELDS
    if scope[f] and scope[f] isnt (build[f] or '') then return false
  if scope.extras_key and scope.extras_key isnt (build.extras_key or '') then return false
  true

# ── counts and rates ─────────────────────────────────────────────────────────

emptyCounts = ->
  { total: 0, pass: 0, fail: 0, skip: 0, warning: 0, quarantined_total: 0, quarantined_pass: 0, quarantined_fail: 0, quarantined_skip: 0 }

COUNT_KEYS = Object.keys(emptyCounts())

# Only present when the failure analysis was asked for (include_failure_analysis)
ANALYSIS_KEYS = ['failed_investigated', 'failed_auto_triaged', 'failed_unanalyzed']

addCounts = (into, c) ->
  COUNT_KEYS.forEach((k) -> into[k] += (c[k] or 0))
  ANALYSIS_KEYS.forEach((k) -> if c[k]? then into[k] = (into[k] or 0) + c[k])
  into

# ── failure analysis ─────────────────────────────────────────────────────────

testKey = (product, type, uid) -> "#{product}|#{type}|#{uid}"

# Splits the failing tests of builds into analyzed and not analyzed.
#   failing:             [{ buildId, product, type, uid, name }], one per failing test of a build (its newest result)
#   quarantinedByBuild:  { buildId: Set of uids }, failing tests that are quarantined are left out (the UI hides them)
#   investigated:        Map of testKey(product, type, uid) -> { auto: true when the triage was automatic }
# A failing test is analyzed when it has an investigation (by a person or an automatic triage); assigned is not analyzed.
# Resolves { buildId: { failed_investigated, failed_auto_triaged (a part of failed_investigated), failed_unanalyzed, _unanalyzed } }.
classifyFailures = (failing, quarantinedByBuild, investigated) ->
  out = {}
  failing.forEach((f) ->
    o = out[f.buildId] ?= { failed_investigated: 0, failed_auto_triaged: 0, failed_unanalyzed: 0, _unanalyzed: [] }
    q = quarantinedByBuild[f.buildId]
    if q and q.has(f.uid) then return
    inv = investigated.get(testKey(f.product, f.type, f.uid))
    if inv
      o.failed_investigated += 1
      if inv.auto then o.failed_auto_triaged += 1
    else
      o.failed_unanalyzed += 1
      o._unanalyzed.push({ product: f.product, type: f.type, uid: f.uid, name: f.name })
  )
  out

# Distinct tests that failed without analysis in these lanes (one test that fails every night counts once).
# Resolves { count, tests: [{ product, type, uid, name, failed_in }] } with the first `cap` tests, most repeated first.
distinctUnanalyzed = (lanes, cap = 50) ->
  byKey = {}
  lanes.forEach((l) ->
    if l.did_not_run then return
    (l._unanalyzed or []).forEach((t) ->
      k = testKey(t.product, t.type, t.uid)
      e = byKey[k] ?= { product: t.product, type: t.type, uid: t.uid, name: t.name, failed_in: 0 }
      e.failed_in += 1
    )
  )
  all = Object.keys(byKey).map((k) -> byKey[k])
  all.sort((a, b) -> b.failed_in - a.failed_in or (if a.uid < b.uid then -1 else if a.uid > b.uid then 1 else 0))
  { count: all.length, tests: all.slice(0, cap) }

# Adds counted_total, pass_rate and pass_rate_excl_quarantine to a counts object (mutates and returns it).
# pass_rate = pass / counted_total. pass_rate_excl_quarantine = (pass - quarantined_pass) / (counted_total - quarantined counted).
# excludeSkipped takes skipped tests out of both totals.
withRates = (c, excludeSkipped = false) ->
  counted  = c.total - (if excludeSkipped then c.skip else 0)
  qCounted = c.quarantined_total - (if excludeSkipped then c.quarantined_skip else 0)
  rest     = counted - qCounted
  c.counted_total = counted
  c.pass_rate = if counted > 0 then round1(c.pass / counted * 100) else null
  c.pass_rate_excl_quarantine = if rest > 0 then round1((c.pass - c.quarantined_pass) / rest * 100) else null
  c

# ── roll-up ──────────────────────────────────────────────────────────────────

# Sum of the lanes that ran. A lane with no tests is flagged did_not_run elsewhere and adds nothing here.
sumLanes = (lanes, excludeSkipped) ->
  sum = emptyCounts()
  lanes.forEach((l) -> if not l.did_not_run then addCounts(sum, l))
  withRates(sum, excludeSkipped)

# Cycles (each { build_number, start_time, lanes: [counts + product, type, did_not_run] }, optionally tagged
# with `preset`) into Toronto days or Sun–Sat weeks. Returns periods, oldest first. Each period has the summed
# counts and both rates, and `groups`: the same sums per product + type (the UI / API split of a scorecard).
rollup = (cycles, groupBy, excludeSkipped = false) ->
  keyOf = if groupBy is 'week' then weekKey else dayKey
  periods = {}
  cycles.forEach((cycle) ->
    key = keyOf(new Date(cycle.start_time))
    p = periods[key] ?= { period: key, cycles: 0, lanes: [], did_not_run_lanes: 0 }
    p.cycles += 1
    cycle.lanes.forEach((l) ->
      if l.did_not_run then p.did_not_run_lanes += 1
      p.lanes.push(l)
    )
  )
  Object.keys(periods).sort().map((key) ->
    p = periods[key]
    groups = {}
    p.lanes.forEach((l) ->
      if l.did_not_run then return
      gk = "#{l.product}|#{l.type}"
      g = groups[gk] ?= Object.assign({ product: l.product, type: l.type }, emptyCounts())
      addCounts(g, l)
    )
    out = { period: key }
    if groupBy is 'week' then out.to = weekEndKey(key)
    out.cycles = p.cycles
    out.did_not_run_lanes = p.did_not_run_lanes
    Object.assign(out, sumLanes(p.lanes, excludeSkipped))
    if p.lanes.some((l) -> l._unanalyzed)
      d = distinctUnanalyzed(p.lanes, 50)
      out.failed_unanalyzed_distinct = d.count
      out.unanalyzed_tests = d.tests
    out.groups = Object.keys(groups).sort().map((gk) -> withRates(groups[gk], excludeSkipped))
    out
  )

module.exports = {
  TIMEZONE, COUNTING_RULES, parseBound, dayKey, weekKey, weekEndKey, torontoMidnight,
  splitIncomplete, startedInRange, quarantineAppliesToBuild, emptyCounts, addCounts, withRates, sumLanes, rollup,
  ANALYSIS_KEYS, ANALYSIS_RULE, INCOMPLETE_RULE, testKey, classifyFailures, distinctUnanalyzed
}
