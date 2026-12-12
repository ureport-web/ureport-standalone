# Deletes the builds of a PurgeJob slowly and safely, in the background. A job of kind 'strip_steps' does the same walk but only
# takes the steps out of the tests (the test rows and the builds stay).
#
# Why it exists: one Test.deleteMany over a whole lane inside the HTTP request is slow (every test has 9
# indexes to update), cannot be paused or measured, and when it fails after the builds are gone the
# leftover tests can never be found again. So here:
#   - tests go first, in small batches by explicit _id, and the build record goes last (a retry or a
#     takeover always finds the build and continues). Small builds are emptied several at a time, so a lane
#     of many builds with few tests each does not cost one round trip per build
#   - the batch size adapts to how fast this database is (aim for TARGET_MS per batch) and the pause grows
#     when the database is slow
#   - progress, speed and the lease are written to the PurgeJob after every batch, so a page refresh shows
#     the progress, a cancel is seen before the next batch, and another worker takes over a dead one
#
# deps are injected so the logic can be tested with fakes:
#   { Test, Build, PurgeJob, logger, onFinished(job), now(), sleep(ms, cb), token }

START_BATCH = 100
MIN_BATCH = 20
MAX_BATCH = 2000
# builds emptied together: as many as fit a batch at the tests per build seen so far, at most MAX_GROUP
MAX_GROUP = 100
INITIAL_AVG_TESTS = 50
TARGET_MS = 1000
SLOW_MS = 10000
BASE_PAUSE_MS = 50
PAUSE_FACTOR = 1
LEASE_MS = 2 * 60 * 1000
KEEP_DAYS = 7
DAY_MS = 24 * 60 * 60 * 1000

clamp = (v, lo, hi) -> Math.max(lo, Math.min(hi, v))

# the next batch size from how long the last one took
nextBatchSize = (n, ms) ->
  return MIN_BATCH if ms > SLOW_MS
  clamp(Math.round(n * clamp(TARGET_MS / Math.max(ms, 1), 0.5, 2)), MIN_BATCH, MAX_BATCH)

pauseAfter = (ms) -> Math.max(BASE_PAUSE_MS, Math.round(ms * PAUSE_FACTOR))

# a stable text for an exact-lane payload: same lane, same key, whatever the order of the fields
stableKey = (value) ->
  return 'null' unless value?
  return JSON.stringify(value) unless typeof value is 'object'
  return '[' + value.map(stableKey).join(',') + ']' if Array.isArray(value)
  '{' + Object.keys(value).sort().map((k) -> JSON.stringify(k) + ':' + stableKey(value[k])).join(',') + '}'

# what the API returns: everything except the (long) list of build ids
toView = (job) ->
  j = if job?.toObject then job.toObject() else job
  return null unless j
  seconds = (j.total_batch_ms or 0) / 1000
  {
    id: String(j._id)
    source: j.source
    kind: j.kind or 'purge'
    until: j.until or null
    status: j.status
    product: j.product or null
    type: j.type or null
    lane_key: j.lane_key or null
    total_builds: j.total_builds or 0
    builds_deleted: j.builds_deleted or 0
    total_tests: if j.total_tests? then j.total_tests else null
    deleted_tests: j.deleted_tests or 0
    batches: j.batches or 0
    avg_batch_ms: if j.batches > 0 then Math.round(j.total_batch_ms / j.batches) else null
    max_batch_ms: j.max_batch_ms or 0
    tests_per_second: if seconds > 0 and j.deleted_tests > 0 then Math.round(j.deleted_tests / seconds) else null
    slow: !!j.slow
    cancel_requested: !!j.cancel_requested
    started_by_name: j.started_by_name or null
    started_at: j.started_at
    finished_at: j.finished_at or null
    error: j.error or null
    dry_run: !!j.dry_run
    result: j.result or null
    window_start: j.window_start or null
    window_end: j.window_end or null
  }

# One batch of tests of the builds in `group`, by explicit _id. cb(err, { deleted, ms, empty }): empty is true when no
# test was left. Shared by the manual purge (this file) and the data-retention plugin, so both delete the same way.
deleteTestBatch = (deps, group, n, cb) ->
  { Test } = deps
  now = deps.now or -> Date.now()
  t0 = now()
  Test.find({ build: { $in: group } }).select('_id').limit(n).lean().exec (err, docs) ->
    return cb(err) if err
    return cb(null, { deleted: 0, ms: now() - t0, empty: true }) if not docs or docs.length is 0
    Test.deleteMany({ _id: { $in: docs.map((d) -> d._id) } }).exec (err2, rs) ->
      return cb(err2) if err2
      cb(null, { deleted: (if rs?.deletedCount? then rs.deletedCount else docs.length), ms: now() - t0, empty: false })

# One batch of tests of the builds in `group` that still have steps: the steps are unset, the rows stay. cb(err, { modified, ms,
# empty }). Tests whose steps are gone no longer match, so the next batch moves on and a stopped job goes on where it was.
# Shared by the manual strip-steps job (this file) and level 0 of the data-retention plugin.
stripStepsBatch = (deps, group, n, cb) ->
  { Test } = deps
  now = deps.now or -> Date.now()
  t0 = now()
  query = { build: { $in: group }, $or: [{ setup: { $exists: true } }, { body: { $exists: true } }, { teardown: { $exists: true } }] }
  Test.find(query).select('_id').limit(n).lean().exec (err, docs) ->
    return cb(err) if err
    return cb(null, { modified: 0, ms: now() - t0, empty: true }) if not docs or docs.length is 0
    Test.updateMany({ _id: { $in: docs.map((d) -> d._id) } }, { $unset: { setup: '', body: '', teardown: '' } }).exec (err2, rs) ->
      return cb(err2) if err2
      modified = if rs?.nModified? then rs.nModified else if rs?.modifiedCount? then rs.modifiedCount else docs.length
      cb(null, { modified: modified, ms: now() - t0, empty: false })

# how many builds to empty together: as many as fit in a batch at the tests per build seen so far
groupSizeFor = (n, avgTests) -> clamp(Math.floor(n / Math.max(avgTests, 1)), 1, MAX_GROUP)

createPurgeRunner = (deps) ->
  { Test, Build, PurgeJob, logger } = deps
  now = deps.now or -> Date.now()
  sleep = deps.sleep or (ms, cb) -> setTimeout(cb, ms)
  token = deps.token or "#{process.pid}-#{Math.random().toString(36).slice(2)}"
  inProcess = {}

  # write progress only if this worker still owns the job; null back means the lease is lost
  save = (job, state, extra, cb) ->
    set = Object.assign({
      cursor: state.cursor
      builds_deleted: state.builds
      deleted_tests: state.tests
      batches: state.batches
      total_batch_ms: state.batchMs
      max_batch_ms: state.maxMs
      slow: state.slow
      locked_until: new Date(now() + LEASE_MS)
    }, extra or {})
    PurgeJob.findOneAndUpdate({ _id: job._id, owner: token }, { $set: set }, { new: true }).exec(cb)

  finish = (job, state, status, error, cb) ->
    extra = { status: status, finished_at: new Date(now()), expire_at: new Date(now() + KEEP_DAYS * DAY_MS), owner: null, locked_until: null }
    extra.error = String(error) if error
    save job, state, extra, (err, updated) ->
      logger.error("[purge] cannot close job #{job._id}", err) if err
      try
        deps.onFinished(updated) if updated and deps.onFinished
      catch e
        logger.error('[purge] onFinished failed', e)
      delete inProcess[String(job._id)]
      cb?(err, updated)

  runJob = (job, cb) ->
    key = String(job._id)
    return cb?() if inProcess[key]
    inProcess[key] = true
    ids = job.build_ids or []
    state =
      cursor: job.cursor or 0
      builds: job.builds_deleted or 0
      tests: job.deleted_tests or 0
      batches: job.batches or 0
      batchMs: job.total_batch_ms or 0
      maxMs: job.max_batch_ms or 0
      slow: !!job.slow
    n = if state.slow then MIN_BATCH else START_BATCH

    fail = (err) ->
      logger.error("[purge] job #{key} failed", err)
      finish(job, state, 'failed', (err and err.message) or err, cb)

    strip = job.kind is 'strip_steps'
    group = null        # the builds being emptied now; chosen once, kept until all their tests are gone
    groupTests = 0
    avgTests = INITIAL_AVG_TESTS

    groupSize = -> groupSizeFor(n, avgTests)

    # one step: a batch of tests of the current group of builds, or the build records when no test is left
    step = ->
      return finish(job, state, 'done', null, cb) if state.cursor >= ids.length
      group = ids.slice(state.cursor, state.cursor + groupSize()) unless group
      batchFn = if strip then stripStepsBatch else deleteTestBatch
      batchFn { Test: Test, now: now }, group, n, (err, batch) ->
        return fail(err) if err
        if batch.empty
          # no test is left in any build of the group (or none has steps): now the build records can go, or the builds are marked
          finishGroup = if strip
            (cb2) -> Build.updateMany({ _id: { $in: group } }, { $set: { steps_removed_at: new Date(now()) } }).exec(cb2)
          else
            (cb2) -> Build.deleteMany({ _id: { $in: group } }).exec(cb2)
          return finishGroup (err2) ->
            return fail(err2) if err2
            # tests per build seen in this group, smoothed with the earlier estimate, sizes the next group
            avgTests = Math.round((avgTests + groupTests / group.length) / 2)
            state.cursor += group.length
            state.builds += group.length
            group = null
            groupTests = 0
            afterWrite(0)
        ms = batch.ms
        changed = if strip then batch.modified else batch.deleted
        state.tests += changed
        groupTests += changed
        state.batches++
        state.batchMs += ms
        state.maxMs = Math.max(state.maxMs, ms)
        state.slow = true if ms > SLOW_MS
        n = nextBatchSize(n, ms)
        afterWrite(pauseAfter(ms))

    afterWrite = (pauseMs) ->
      save job, state, null, (err, updated) ->
        return fail(err) if err
        if not updated
          # the lease is lost (another worker has the job): stop without touching the job
          delete inProcess[key]
          return cb?()
        return finish(job, state, 'cancelled', null, cb) if updated.cancel_requested
        if pauseMs > 0 then sleep(pauseMs, step) else step()

    step()

  # take a running job nobody works on (its worker died or the server restarted) and continue it
  adopt = (cb) ->
    PurgeJob.findOneAndUpdate(
      { status: 'running', source: 'manual', $or: [{ locked_until: null }, { locked_until: { $lt: new Date(now()) } }] },
      { $set: { owner: token, locked_until: new Date(now() + LEASE_MS) } },
      { new: true }
    ).exec (err, job) ->
      if err
        logger.error('[purge] adopt failed', err)
        return cb?()
      return cb?() unless job
      logger.info("[purge] took over job #{job._id} at #{job.cursor}/#{job.build_ids?.length}")
      runJob job, -> adopt(cb)

  # the owner starts a job it has just created
  start = (job) -> setImmediate -> runJob(job)

  startSweeper = (intervalMs = 60000) ->
    timer = setInterval (-> adopt()), intervalMs
    timer.unref() if timer.unref
    setTimeout (-> adopt()), 10000
    timer

  { runJob, adopt, start, startSweeper, token }

module.exports = { createPurgeRunner, deleteTestBatch, stripStepsBatch, groupSizeFor, toView, stableKey, nextBatchSize, pauseAfter, START_BATCH, MIN_BATCH, MAX_BATCH, MAX_GROUP, TARGET_MS, SLOW_MS, LEASE_MS }
