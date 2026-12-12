# Reads and computes every Insights area. The /api/insights routes and the MCP tools both call these, so the
# UI and an MCP client cannot disagree. Reads only.
#
# Every function takes (opts, callback) and calls back (err, result), result without the `period`.
# opts = { since: Date, until: Date, tzOffsetMin, product, type, groupBy }  (overlap uses only product and type)
async = require('async')
QuarantinedTest = require('../models/quarantined_test')
QuarantineHistory = require('../models/quarantine_history')
InvestigatedTest = require('../models/investigated_test')
Assignment = require('../models/assignment')
User = require('../models/user')
Build = require('../models/build')
Test = require('../models/test')
TestRelation = require('../models/test_relation')
AiAnalysis = require('../models/ai_analysis')
logger = require('./logger')
{ computeQuarantineInsights } = require('./quarantine_insights')
{ computeTriageInsights } = require('./triage_insights')
{ computeAssignmentInsights } = require('./assignment_insights')
{ computeOverlapInsights } = require('./overlap_insights')
{ computeSpeedInsights, binMidpointMs, LN_BIN_RATIO } = require('./speed_insights')
{ computeFlakyInsights, testKey } = require('./flaky_insights')
{ computeAiAccuracyInsights } = require('./ai_accuracy_insights')
RelationGroups = require('./relation_groups')
{ sampleBuilds } = require('./build_sampling')

LIVE_FIELDS = 'uid product type scope rule_name is_active is_exempt cycle quarantined_at'
HISTORY_FIELDS = 'uid product type scope rule_name resolved_by cycle quarantined_at resolved_at'
# Not the failure or the comments: they are large and not counted
TRIAGE_FIELDS = 'uid product type user caused_by tracking.track_number create_at is_auto_triaged auto_triage_match_type configuration.ttl'
ASSIGNMENT_FIELDS = 'uid product type username state assign_at assigned_by_username'
OVERLAP_QUARANTINE_FIELDS = 'uid product type rule_name cycle quarantined_at'
OVERLAP_ASSIGNMENT_FIELDS = 'uid product type username assign_at'
OVERLAP_TRIAGE_FIELDS = 'uid product type caused_by create_at is_auto_triaged configuration.ttl'
RUN_STATUSES = ['PASS', 'FAIL', 'RERUN_PASS']
CHUNK = 500
# The reads of whole collections stop at READ_LIMIT rows. They ask for one more, so a result can say that the
# rest were left out (truncated: true) instead of looking complete. They read the newest rows first (by _id,
# which is indexed), so what is left out is the oldest.
READ_LIMIT = 50000
cap = (docs) -> (docs or []).slice(0, READ_LIMIT)
over = (docs) -> (docs?.length or 0) > READ_LIMIT

inRange = (date, since, untilDate) ->
  return false unless date
  t = new Date(date).getTime()
  t >= since.getTime() and t <= untilDate.getTime()

chunks = (list, size) -> (list.slice(i, i + size) for i in [0...list.length] by size)

fail = (what, callback) -> (err) ->
  logger.error "[insights] #{what} read error", err
  callback err

# TestRelation rows (teams, components) of the tests in `rows`, read for their uids only and in chunks.
# Calls back with the map from RelationGroups.indexRelations.
readRelations = (rows, callback) ->
  uids = Object.keys(rows.reduce(((m, r) -> m[r.uid] = true if r.uid; m), {}))
  return callback(null, {}) unless uids.length
  async.mapLimit chunks(uids, CHUNK), 3, ((chunk, done) ->
    TestRelation.find({ uid: { $in: chunk } }).select('uid product type teams components').lean().exec done
  ), (err, parts) ->
    return fail('relations', callback)(err) if err
    callback null, RelationGroups.indexRelations([].concat.apply([], parts))

# Adds byGroup to a result when opts.groupBy is team or component
withGroups = (opts, result, currentRows, periodRows, callback) ->
  return callback(null, result) unless RelationGroups.isValidGroupBy(opts.groupBy)
  readRelations currentRows.concat(periodRows), (err, relMap) ->
    return callback(err) if err
    result.byGroup = RelationGroups.computeByGroup(currentRows, periodRows, relMap, opts.groupBy)
    callback null, result

laneFilter = (opts) -> (r) -> (not opts.product or r.product is opts.product) and (not opts.type or r.type is opts.type)

# Every stay that ended in or after the period: that covers the ones that started or ended inside it, and the
# later stays of the same tests, which "came back" is worked out from. (History rows exist only for stays
# that have ended, so a stay that started in the period and has not ended is a live row.)
quarantine = (opts, callback) ->
  QuarantinedTest.find({ $or: [{ is_active: true }, { is_exempt: true }] })
    .select(LIVE_FIELDS).sort({ _id: -1 }).limit(READ_LIMIT + 1).lean().exec (liveErr, live) ->
      return fail('quarantine live', callback)(liveErr) if liveErr
      QuarantineHistory.find({ resolved_at: { $gte: opts.since } })
        .select(HISTORY_FIELDS).sort({ _id: -1 }).limit(READ_LIMIT + 1).lean().exec (histErr, history) ->
          return fail('quarantine history', callback)(histErr) if histErr
          truncated = over(live) or over(history)
          live = cap(live)
          history = cap(history)
          result = computeQuarantineInsights(live, history, {
            since: opts.since, until: opts.until, tzOffsetMin: opts.tzOffsetMin, product: opts.product, type: opts.type
          })
          result.truncated = truncated
          inLane = laneFilter(opts)
          current = live.filter (d) -> d.is_active and inLane(d)
          entered = current.filter((d) -> inRange(d.quarantined_at, opts.since, opts.until))
            .concat(history.filter((h) -> inLane(h) and inRange(h.quarantined_at, opts.since, opts.until)))
          withGroups opts, result, current, entered, callback

# Triage rows have a creation date and no end, so this counts what was created in the period and what is
# on record now.
triage = (opts, callback) ->
  InvestigatedTest.find({}).select(TRIAGE_FIELDS).sort({ _id: -1 }).limit(READ_LIMIT + 1).lean().exec (err, docs) ->
    return fail('triage', callback)(err) if err
    truncated = over(docs)
    docs = cap(docs)
    # Names of the people who triaged in the period; the rows only hold their ids
    userIds = []
    seen = {}
    for d in docs when d.user? and not d.is_auto_triaged and d.create_at and inRange(d.create_at, opts.since, opts.until)
      id = String(d.user)
      unless seen[id]
        seen[id] = true
        userIds.push id
    finish = (userNames) ->
      result = computeTriageInsights(docs, userNames, {
        since: opts.since, until: opts.until, tzOffsetMin: opts.tzOffsetMin, product: opts.product, type: opts.type
      })
      result.truncated = truncated
      inLane = laneFilter(opts)
      current = docs.filter inLane
      created = current.filter (d) -> inRange(d.create_at, opts.since, opts.until)
      withGroups opts, result, current, created, callback
    return finish({}) unless userIds.length
    User.find({ _id: { $in: userIds } }).select('username').lean().exec (uErr, users) ->
      # a missing name only costs the label, not the numbers
      logger.error '[insights] triage user read error', uErr if uErr
      names = {}
      names[String(u._id)] = u.username for u in (users or [])
      finish names

# Assignments have the day they were made and a state, but no date for when they were closed, so this counts
# what was assigned in the period, what is open now and for how long, and never how long one took to resolve.
assignment = (opts, callback) ->
  Assignment.find({}).select(ASSIGNMENT_FIELDS).sort({ _id: -1 }).limit(READ_LIMIT + 1).lean().exec (err, docs) ->
    return fail('assignment', callback)(err) if err
    truncated = over(docs)
    docs = cap(docs)
    result = computeAssignmentInsights(docs, {
      since: opts.since, until: opts.until, tzOffsetMin: opts.tzOffsetMin, product: opts.product, type: opts.type
    })
    result.truncated = truncated
    inLane = laneFilter(opts)
    current = docs.filter (a) -> a.state is 'OPEN' and inLane(a)
    assigned = docs.filter (a) -> inLane(a) and inRange(a.assign_at, opts.since, opts.until)
    withGroups opts, result, current, assigned, callback

# Tests that several workflows hold at once. A snapshot of now, so there is no period.
overlap = (opts, callback) ->
  QuarantinedTest.find({ is_active: true }).select(OVERLAP_QUARANTINE_FIELDS).sort({ _id: -1 }).limit(READ_LIMIT + 1).lean().exec (qErr, quarantined) ->
    return fail('overlap quarantine', callback)(qErr) if qErr
    Assignment.find({ state: 'OPEN' }).select(OVERLAP_ASSIGNMENT_FIELDS).sort({ _id: -1 }).limit(READ_LIMIT + 1).lean().exec (aErr, assignments) ->
      return fail('overlap assignment', callback)(aErr) if aErr
      InvestigatedTest.find({}).select(OVERLAP_TRIAGE_FIELDS).sort({ _id: -1 }).limit(READ_LIMIT + 1).lean().exec (tErr, triages) ->
        return fail('overlap triage', callback)(tErr) if tErr
        result = computeOverlapInsights(cap(quarantined), cap(assignments), cap(triages), { product: opts.product, type: opts.type })
        result.truncated = over(quarantined) or over(assignments) or over(triages)
        callback null, result

# Speed and flaky read tests in the database and ship only summaries to Node: a histogram of durations per
# test, or run and fail counts per test. The builds are read first (a small list), then grouped by lane
# (and day, for speed) so each aggregate runs over the build ids of one bucket. No $lookup.
BUILD_CAP = 20000
BUILD_CHUNK = 500
SPEED_CHUNK = 500
AGG_CONCURRENCY = 6
NAME_CONCURRENCY = 8
FLAKY_UID_CHUNK = 1000
MIN_RUNS_FLAKY = 5

# Builds that started in [from, to] and are not archived: { _id, product, type, start_time }.
# Calls back (err, builds, truncated); truncated is true when there were more builds than BUILD_CAP.
readBuilds = (from, to, match, callback) ->
  query = Object.assign({ start_time: { $gte: from, $lte: to }, is_archive: { $ne: true } }, match or {})
  Build.find(query).select('_id product type start_time').limit(BUILD_CAP + 1).lean().exec (err, builds) ->
    return fail('builds', callback)(err) if err
    builds = builds or []
    callback null, builds.slice(0, BUILD_CAP), builds.length > BUILD_CAP

# The builds a read looks at: a sample of a few per lane and day unless opts.exact (see build_sampling).
# The numbers then describe the sample. Returns { builds, sampling } for the log and the response.
pickBuilds = (builds, opts) ->
  used = if opts.exact then builds else sampleBuilds(builds, { tzOffsetMin: opts.tzOffsetMin })
  { builds: used, info: { sampled: not opts.exact, buildsInPeriod: builds.length, buildsRead: used.length } }

runMatch = (ids) ->
  { build: { $in: ids }, is_rerun: false, status: { $in: RUN_STATUSES }, start_time: { $ne: null }, end_time: { $ne: null } }

# Builds where a test failed its first attempt and passed on a retry, per test: the retries are rows with is_rerun true,
# a first attempt that failed is a row with is_rerun false and status FAIL, in the same build. A person overriding a
# result to pass is not a retry (that row is not a rerun), so it does not count.
retryRecoveredPipeline = (ids) -> [
  { $match: { build: { $in: ids }, $or: [{ is_rerun: false, status: 'FAIL' }, { is_rerun: true, status: { $in: ['PASS', 'RERUN_PASS'] } }] } }
  { $group: { _id: { build: '$build', uid: '$uid' }, failed: { $max: { $cond: ['$is_rerun', 0, 1] } }, retried: { $max: { $cond: ['$is_rerun', 1, 0] } } } }
  { $match: { failed: 1, retried: 1 } }
  { $group: { _id: '$_id.uid', builds: { $sum: 1 } } }
]

timer = -> t = Date.now(); -> Date.now() - t

# The name of a test, from any of its runs; the uid when it has none or the read fails
readNames = (uids, callback) ->
  names = {}
  async.eachLimit uids, NAME_CONCURRENCY, ((uid, done) ->
    Test.findOne({ uid: uid }).select('name').lean().exec (err, doc) ->
      names[uid] = doc.name if not err and doc?.name
      done()
  ), -> callback names

# Test durations (end - start) of the period, and of the period before it as the baseline for "slower".
# The builds are grouped by lane only, in chunks, and one aggregate per chunk groups the durations into 5% bins
# per test, per day and per period, so the runs never leave the database and the number of queries stays small
# (a query costs far more than the rows it returns). Days and periods come from the TEST's own start time, in the
# viewer's time zone; the numbers are approximate within about 5%.
DAY_MS = 86400000
speed = (opts, callback) ->
  total = timer()
  length = opts.until.getTime() - opts.since.getTime()
  from = new Date(opts.since.getTime() - length)
  tzMs = (opts.tzOffsetMin or 0) * 60000
  readTime = timer()
  readBuilds from, opts.until, {}, (err, allBuilds, truncated) ->
    return callback(err) if err
    buildsMs = readTime()
    picked = pickBuilds(allBuilds, opts)
    builds = picked.builds
    lanes = {}
    (lanes["#{b.product or ''}\u0000#{b.type or ''}"] ?= { product: b.product, type: b.type, ids: [] }).ids.push b._id for b in builds
    jobs = []
    for k, lane of lanes
      for ids in chunks(lane.ids, SPEED_CHUNK)
        jobs.push { product: lane.product, type: lane.type, ids: ids }
    rows = []
    aggTime = timer()
    async.eachLimit jobs, AGG_CONCURRENCY, ((job, done) ->
      match = runMatch(job.ids)
      # only the runs inside the window: a build that straddles it must not leak runs from outside
      match.start_time = { $gte: from, $lte: opts.until }
      Test.aggregate([
        { $match: match }
        { $project: {
            uid: 1
            d: { $subtract: ['$end_time', '$start_time'] }
            t: { $subtract: [{ $subtract: ['$start_time', new Date(0)] }, tzMs] }
            side: { $cond: [{ $gte: ['$start_time', opts.since] }, 1, 0] }
        } }
        { $match: { d: { $gt: 0 } } }
        { $group: { _id: { uid: '$uid', day: { $floor: { $divide: ['$t', DAY_MS] } }, side: '$side', bin: { $floor: { $divide: [{ $ln: '$d' }, LN_BIN_RATIO] } } }, n: { $sum: 1 } } }
      ]).exec (aErr, groups) ->
        return done(aErr) if aErr
        for g in (groups or [])
          # the start of the viewer's day: local = UTC - offset, so UTC = local + offset
          rows.push { uid: g._id.uid, product: job.product, type: job.type, buildStart: new Date(g._id.day * DAY_MS + tzMs), period: (if g._id.side is 1 then 'current' else 'previous'), ms: binMidpointMs(g._id.bin), weight: g.n }
        done()
    ), (aErr) ->
      return fail('speed runs', callback)(aErr) if aErr
      aggMs = aggTime()
      computeTime = timer()
      result = computeSpeedInsights(rows, { since: opts.since, until: opts.until, tzOffsetMin: opts.tzOffsetMin or 0, product: opts.product, type: opts.type })
      computeMs = computeTime()
      listed = result.regressions.concat(result.slowest)
      uids = Object.keys(listed.reduce(((m, x) -> m[x.uid] = true; m), {}))
      nameTime = timer()
      readNames uids, (names) ->
        x.name = names[x.uid] or x.uid for x in listed
        result.truncated = truncated
        Object.assign(result, picked.info)
        logger.info "[insights] speed sampled=#{builds.length}/#{allBuilds.length} builds exact=#{!!opts.exact} (#{buildsMs} ms) lanes=#{Object.keys(lanes).length} chunks=#{jobs.length} aggregates=#{jobs.length} (#{aggMs} ms) rows=#{rows.length} names=#{uids.length} (#{nameTime()} ms) compute=#{computeMs} ms total=#{total()} ms#{if truncated then ' TRUNCATED' else ''}"
        callback null, result

# Tests that switch between pass and fail in the period; those in quarantine now are flagged, not dropped.
# Phase 1 counts runs and fails per test in the database, per lane. Phase 2 reads the ordered runs of only
# the tests that could be flaky (5 or more runs, at least one fail, not nearly always failing).
flaky = (opts, callback) ->
  total = timer()
  match = {}
  match.product = opts.product if opts.product
  match.type = opts.type if opts.type
  readTime = timer()
  readBuilds opts.since, opts.until, match, (err, allBuilds, truncated) ->
    return callback(err) if err
    buildsMs = readTime()
    # Flips are counted over the runs of the builds read, in order. With a sample (the default) that is a few
    # builds per lane and day, so a flip between two runs that are both sampled is seen and one that falls
    # between sampled builds can be missed; the 5 runs and 2 flips thresholds are applied to the sample.
    picked = pickBuilds(allBuilds, opts)
    builds = picked.builds
    lanes = {}
    byId = {}
    for b in builds
      byId[String(b._id)] = b
      (lanes["#{b.product or ''}\u0000#{b.type or ''}"] ?= { product: b.product, type: b.type, ids: [] }).ids.push b._id
    countTime = timer()
    counted = {}
    recovered = {}
    jobs = []
    for k, lane of lanes
      for ids in chunks(lane.ids, BUILD_CHUNK)
        jobs.push { key: k, ids: ids }
    async.eachLimit jobs, AGG_CONCURRENCY, ((job, done) ->
      Test.aggregate([
        { $match: runMatch(job.ids) }
        { $group: { _id: '$uid', runs: { $sum: 1 }, fails: { $sum: { $cond: [{ $eq: ['$status', 'FAIL'] }, 1, 0] } } } }
      ]).exec (aErr, groups) ->
        return done(aErr) if aErr
        laneCounts = (counted[job.key] ?= {})
        for g in (groups or [])
          c = (laneCounts[g._id] ?= { runs: 0, fails: 0 })
          c.runs += g.runs
          c.fails += g.fails
        # the retry counts of the same builds; a failed read only costs the counts, not the list
        Test.aggregate(retryRecoveredPipeline(job.ids)).exec (rErr, rGroups) ->
          logger.error '[insights] flaky retry read error', rErr if rErr
          for g in (rGroups or [])
            rk = "#{job.key}\u0000#{g._id}"
            recovered[rk] = (recovered[rk] or 0) + g.builds
          done()
    ), (aErr) ->
      return fail('flaky counts', callback)(aErr) if aErr
      countMs = countTime()
      considered = 0
      runTime = timer()
      rows = []
      wanted = {}
      for k, laneCounts of counted
        for uid, c of laneCounts when c.runs >= MIN_RUNS_FLAKY
          considered++
          wanted[uid] = true if c.fails >= 1 and c.fails / c.runs < 0.9
      # One query per 1000 candidate tests, across every lane: by uid (indexed) inside the period, and the lane
      # of each run comes from its build. That is far fewer queries than one per lane and build chunk, and a
      # candidate's runs are only its own, never the whole content of the builds.
      uidChunks = chunks(Object.keys(wanted), FLAKY_UID_CHUNK)
      slack = 2 * 86400000
      from = new Date(opts.since.getTime() - slack)
      to = new Date(opts.until.getTime() + slack)
      async.eachLimit uidChunks, AGG_CONCURRENCY, ((uids, done) ->
        match = { uid: { $in: uids }, is_rerun: false, status: { $in: RUN_STATUSES }, start_time: { $gte: from, $lte: to }, end_time: { $ne: null } }
        Test.find(match).select('uid build status start_time').lean().exec (tErr, tests) ->
          return done(tErr) if tErr
          for t in (tests or [])
            b = byId[String(t.build)]
            continue unless b
            rows.push { uid: t.uid, name: t.uid, product: b.product, type: b.type, buildStart: b.start_time, startTime: t.start_time, pass: t.status isnt 'FAIL' }
          done()
      ), (rErr) ->
        return fail('flaky runs', callback)(rErr) if rErr
        runMs = runTime()
        computeTime = timer()
        result = computeFlakyInsights(rows, { retryRecovered: recovered })
        # candidates are all there is to the counts of phase 1; the tests considered include the ones that never failed
        result.testsConsidered = considered
        computeMs = computeTime()
        listed = result.candidates.concat(result.recoveredByRetry or [])
        finish = (names) ->
          c.name = names[c.uid] or c.uid for c in listed
          result.truncated = truncated
          Object.assign(result, picked.info)
          logger.info "[insights] flaky sampled=#{builds.length}/#{allBuilds.length} builds exact=#{!!opts.exact} (#{buildsMs} ms) count aggregates=#{jobs.length} (#{countMs} ms) run reads=#{uidChunks.length} rows=#{rows.length} (#{runMs} ms) compute=#{computeMs} ms total=#{total()} ms#{if truncated then ' TRUNCATED' else ''}"
          callback null, result
        uids = (c.uid for c in listed)
        return finish({}) unless uids.length
        QuarantinedTest.find({ is_active: true, uid: { $in: uids } }).select('uid product type').lean().exec (qErr, qs) ->
          # a missing flag only costs the flag, not the list
          logger.error '[insights] flaky quarantine read error', qErr if qErr
          keys = {}
          keys[testKey(q)] = true for q in (qs or [])
          c.quarantined = keys[testKey(c)] is true for c in listed
          readNames uids, finish

# AI root cause category against what a person said the cause was, over the analyses made in the period.
aiAccuracy = (opts, callback) ->
  AiAnalysis.find({ created_at: { $gte: opts.since, $lte: opts.until } })
    .select('product type result.root_cause_category human_caused_by created_at').sort({ _id: -1 }).limit(READ_LIMIT + 1).lean().exec (err, docs) ->
      return fail('ai accuracy', callback)(err) if err
      rows = cap(docs).map (d) -> { product: d.product, type: d.type, category: d.result?.root_cause_category, human: d.human_caused_by }
      result = computeAiAccuracyInsights(rows, { product: opts.product, type: opts.type })
      result.truncated = over(docs)
      callback null, result

module.exports = { quarantine, triage, assignment, overlap, speed, flaky, aiAccuracy }
