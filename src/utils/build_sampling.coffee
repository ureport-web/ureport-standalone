# Which builds a speed or flaky read looks at. Reading every test of every build of a period costs minutes on a
# large installation (the cost is the tests scanned), so by default only a few builds per lane and day are read,
# spread evenly over the day. Pure: the service reads the builds, this picks.

SAMPLE_BUILDS_PER_LANE_DAY = 3
DAY_MS = 86400000

laneDayKey = (b, tzOffsetMin) ->
  day = Math.floor((new Date(b.start_time).getTime() - tzOffsetMin * 60000) / DAY_MS)
  "#{b.product or ''}\u0000#{b.type or ''}\u0000#{day}"

# Indexes of `count` items spread evenly over n (n > count), the first and the last always among them
evenIndexes = (n, count) ->
  return [0] if count <= 1
  seen = {}
  out = []
  for i in [0...count]
    idx = Math.round(i * (n - 1) / (count - 1))
    continue if seen[idx]
    seen[idx] = true
    out.push idx
  out

# builds  { _id, product, type, start_time }
# opts    { tzOffsetMin, perDay } default 3 per lane and day (the viewer's day)
# -> the builds kept, oldest first within each lane and day (deterministic: same builds, same sample)
sampleBuilds = (builds, opts = {}) ->
  perDay = opts.perDay or SAMPLE_BUILDS_PER_LANE_DAY
  tz = opts.tzOffsetMin or 0
  groups = {}
  (groups[laneDayKey(b, tz)] ?= []).push b for b in builds
  kept = []
  for key, list of groups
    list.sort (a, b) -> new Date(a.start_time) - new Date(b.start_time)
    if list.length <= perDay
      kept.push b for b in list
    else
      kept.push list[i] for i in evenIndexes(list.length, perDay)
  kept

module.exports = { sampleBuilds, SAMPLE_BUILDS_PER_LANE_DAY }
