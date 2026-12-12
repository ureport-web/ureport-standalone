# Roll-ups for the MCP tools, so a client sees the shape of a result without reading every row.
# Pure helpers, no database access.

# How the failures were picked up. A failure can be in several of the first three counts.
# auto_triaged_only = only an automatic triage, nobody has picked it up.
handledBreakdown = (failures) ->
  count = (fn) -> failures.filter(fn).length
  total: failures.length
  quarantined: count((f) -> f.quarantine)
  assigned: count((f) -> f.assignment)
  investigated_by_person: count((f) -> f.investigated and not f.investigated.is_auto_triaged)
  auto_triaged_only: count((f) -> f.investigated and f.investigated.is_auto_triaged and not f.quarantine and not f.assignment)
  unhandled: count((f) -> not f.handled)

# Values that differ per run but say nothing about the cause become a placeholder, so the same error is one group:
# UUIDs, long hex strings, long numbers and long mixed letter+digit tokens such as session or request ids.
normalizeMessage = (text) ->
  String(text or '')
    .replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi, '<id>')
    .replace(/\b[0-9a-f]{16,}\b/gi, '<id>')
    .replace(/\b\d{6,}\b/g, '<n>')
    .replace(/[A-Za-z0-9_-]{16,}/g, (token) -> if /\d/.test(token) and /[A-Za-z]/.test(token) then '<id>' else token)

# Same error text under one key (ids replaced, whitespace collapsed, cut)
errorKey = (message, maxChars) ->
  text = normalizeMessage(message).replace(/\s+/g, ' ').trim()
  if text is '' then '(no error message)' else text.substring(0, maxChars)

addAll = (target, values) -> (values or []).forEach((v) -> if v and target.indexOf(v) < 0 then target.push(v))

# All new failures grouped by error, biggest first. Each group says where it happens (lanes), who owns it (groups per
# Settings group filter, e.g. { "Owner": ["Team A"] }; empty = no owner) and its teams. offset pages through the groups.
errorGroups = (failures, limit = 10, maxChars = 200, samples = 3, offset = 0) ->
  groups = {}
  failures.forEach((f) ->
    key = errorKey(f.error_message, maxChars)
    g = (groups[key] ?= { error_message: key, count: 0, handled: 0, unhandled: 0, lanes: [], groups: {}, teams: [], tests: [] })
    g.count++
    if f.handled then g.handled++ else g.unhandled++
    addAll(g.lanes, (f.failed_in_lanes or []).map((l) -> l.label))
    addAll(g.teams, f.relations?.teams)
    Object.keys(f.groups or {}).forEach((name) -> addAll((g.groups[name] ?= []), f.groups[name]))
    if g.tests.length < samples then g.tests.push({ uid: f.uid, name: f.name })
  )
  list = Object.keys(groups).map((k) -> groups[k]).sort((a, b) -> (b.count - a.count) or (if a.error_message < b.error_message then -1 else 1))
  { total_groups: list.length, offset: offset, groups: list.slice(offset, offset + limit) }

# New failures per lane (a failure that failed in two lanes counts in both), most first
laneCounts = (failures) ->
  lanes = {}
  failures.forEach((f) ->
    (f.failed_in_lanes or []).forEach((l) ->
      c = (lanes[l.label] ?= { lane: l.label, url: l.url or null, new_failures: 0, unhandled: 0 })
      c.new_failures++
      unless f.handled then c.unhandled++
    )
  )
  Object.keys(lanes).map((k) -> lanes[k]).sort((a, b) -> (b.new_failures - a.new_failures) or (if a.lane < b.lane then -1 else 1))

# Same lane in the older cycle: every field that makes a lane. cycles are newest first.
laneKey = (l) ->
  [l.product, l.type, l.version, l.team, l.browser, l.device, l.platform, l.platform_version, l.stage].map((v) -> v or '').join('|')

round1 = (n) -> Math.round(n * 10) / 10

# Adds previous_build_number, previous_pass_rate and pass_rate_delta (points) to each lane, and
# previous_pass_rate / pass_rate_delta to the combined line. null when the older cycle has no such lane.
addLaneDeltas = (cycles) ->
  cycles.forEach((cycle, i) ->
    older = cycles[i + 1]
    byKey = {}
    if older then older.lanes.forEach((l) -> byKey[laneKey(l)] ?= l)
    cycle.lanes.forEach((l) ->
      prev = byKey[laneKey(l)]
      l.previous_build_number = prev?.build_number ? null
      l.previous_pass_rate = prev?.pass_rate ? null
      l.pass_rate_delta = if prev? and prev.pass_rate? and l.pass_rate? then round1(l.pass_rate - prev.pass_rate) else null
    )
    if cycle.combined
      prevRate = older?.combined?.pass_rate ? null
      cycle.combined.previous_pass_rate = prevRate
      cycle.combined.pass_rate_delta = if prevRate? and cycle.combined.pass_rate? then round1(cycle.combined.pass_rate - prevRate) else null
  )
  cycles

module.exports = { handledBreakdown, errorGroups, laneCounts, addLaneDeltas, laneKey, normalizeMessage }
