chai   = require('chai')
should = chai.should()
{ createPurgeRunner, toView, stableKey, nextBatchSize, START_BATCH, MIN_BATCH, MAX_BATCH, MAX_GROUP, SLOW_MS } = require('../../src/utils/purge_runner')

# In-memory stand-ins for the three models, with the few query shapes the runner uses.
makeWorld = (opts = {}) ->
  world =
    tests: []        # { _id, build }
    builds: {}       # id -> true
    jobs: {}         # id -> job
    events: []       # 'tests:<build>:<n>' and 'build:<build>', in order
    limits: []       # the batch size asked for each find
    finds: []        # how many builds each find covered
    buildCalls: []   # the builds of each build-record delete
    marked: {}       # builds marked steps_removed_at by a strip_steps job
    failStrip: false
    clock: 1000000
    failDelete: false
  # time only moves when the fake DB "works": every find+delete costs opts.cost(batchNumber) ms
  world.batchNo = 0
  world.now = -> world.clock

  matchJob = (job, filter) ->
    return false if filter._id? and String(filter._id) isnt String(job._id)
    return false if filter.owner? and filter.owner isnt job.owner
    return false if filter.status? and filter.status isnt job.status
    return false if filter.source? and filter.source isnt (job.source or 'manual')
    if filter.$or
      ok = filter.$or.some (c) ->
        if c.locked_until is null then not job.locked_until?
        else if c.locked_until?.$lt then job.locked_until? and job.locked_until < c.locked_until.$lt
        else false
      return false unless ok
    true

  exec = (fn) -> { exec: (cb) -> setImmediate -> fn(cb) }

  world.Test =
    find: (q) ->
      sel = {}
      chain =
        select: -> chain
        lean: -> chain
        limit: (n) -> world.limits.push(n); sel.n = n; chain
        exec: (cb) -> setImmediate ->
          wanted = if q.build?.$in then q.build.$in.map(String) else [String(q.build)]
          world.finds.push(wanted.length)
          list = world.tests.filter((t) -> wanted.indexOf(String(t.build)) isnt -1)
          list = list.filter((t) -> t.steps) if q.$or   # the strip query: only tests that still have steps
          cb null, list.slice(0, sel.n)
      chain
    updateMany: (q, u) -> exec (cb) ->
      return cb(new Error('strip failed')) if world.failStrip
      ids = q._id.$in.map(String)
      changed = world.tests.filter((t) -> ids.indexOf(String(t._id)) isnt -1 and t.steps)
      t.steps = false for t in changed
      world.batchNo++
      world.clock += (if opts.cost then opts.cost(world.batchNo) else 100)
      world.events.push("strip:#{changed[0].build}:#{changed.length}") if changed.length
      cb null, { nModified: changed.length }
    deleteMany: (q) -> exec (cb) ->
      return cb(new Error('delete failed')) if world.failDelete
      ids = q._id.$in.map(String)
      before = world.tests.length
      first = world.tests.find((t) -> ids.indexOf(String(t._id)) isnt -1)
      world.tests = world.tests.filter((t) -> ids.indexOf(String(t._id)) is -1)
      world.batchNo++
      world.clock += (if opts.cost then opts.cost(world.batchNo) else 100)
      world.events.push("tests:#{first.build}:#{before - world.tests.length}") if first
      cb null, { deletedCount: before - world.tests.length }

  world.Build =
    updateMany: (q, u) -> exec (cb) ->
      ids = q._id.$in.map(String)
      remaining = world.tests.filter((t) -> ids.indexOf(String(t.build)) isnt -1 and t.steps).length
      world.events.push("marked:#{ids.join(',')}" + (if remaining then ':WITH-STEPS-LEFT' else ''))
      world.marked[id] = u.$set.steps_removed_at for id in ids
      cb null, { nModified: ids.length }
    deleteMany: (q) -> exec (cb) ->
      ids = q._id.$in.map(String)
      remaining = world.tests.filter((t) -> ids.indexOf(String(t.build)) isnt -1).length
      world.events.push("builds:#{ids.join(',')}" + (if remaining then ':WITH-TESTS-LEFT' else ''))
      world.buildCalls.push(ids)
      delete world.builds[id] for id in ids
      cb null, { deletedCount: ids.length }

  world.PurgeJob =
    findOneAndUpdate: (filter, update, options) -> exec (cb) ->
      job = null
      for id, j of world.jobs
        if matchJob(j, filter) then job = j; break
      return cb(null, null) unless job
      Object.assign(job, update.$set)
      cb null, job

  world.logger = { error: (->), info: (->), warn: (->) }
  world.addJob = (fields) ->
    job = Object.assign({ _id: "job#{Object.keys(world.jobs).length + 1}", status: 'running', cursor: 0, builds_deleted: 0, deleted_tests: 0, batches: 0, total_batch_ms: 0, max_batch_ms: 0, slow: false, cancel_requested: false, owner: 'w1', locked_until: new Date(world.clock + 60000), build_ids: [] }, fields)
    world.jobs[job._id] = job
    job
  world.addTests = (build, count) ->
    world.builds[build] = true
    for i in [0...count]
      world.tests.push({ _id: "#{build}-t#{i}", build: build, steps: true })
  world

runner = (world, extra = {}) ->
  createPurgeRunner(Object.assign({
    Test: world.Test, Build: world.Build, PurgeJob: world.PurgeJob, logger: world.logger
    now: world.now, sleep: ((ms, cb) -> setImmediate(cb)), token: 'w1'
  }, extra))

describe 'purge_runner', ->

  describe 'runJob', ->

    it 'deletes the tests first and the build records last, then closes the job', (done) ->
      w = makeWorld()
      w.addTests('b1', 250); w.addTests('b2', 30)
      job = w.addJob({ build_ids: ['b1', 'b2'], total_builds: 2 })
      runner(w).runJob job, ->
        job.status.should.equal 'done'
        job.builds_deleted.should.equal 2
        job.deleted_tests.should.equal 280
        w.tests.length.should.equal 0
        Object.keys(w.builds).length.should.equal 0
        # never a build record while tests of it are left, and every test delete comes before the build delete
        w.events.filter((e) -> /WITH-TESTS-LEFT/.test(e)).length.should.equal 0
        last = w.events.length - 1
        w.events[last].should.match /^builds:/
        w.events.slice(0, last).every((e) -> /^tests:/.test(e)).should.equal true
        should.exist job.finished_at
        should.exist job.expire_at
        should.not.exist job.owner
        done()

    it 'empties many small builds together instead of one round trip per build', (done) ->
      w = makeWorld({ cost: -> 50 })
      for i in [1..60] then w.addTests("b#{i}", 30)
      job = w.addJob({ build_ids: ("b#{i}" for i in [1..60]), total_builds: 60 })
      runner(w).runJob job, ->
        job.status.should.equal 'done'
        job.builds_deleted.should.equal 60
        job.deleted_tests.should.equal 1800
        w.tests.length.should.equal 0
        # far fewer build-record deletes than builds, and no group over the limit
        w.buildCalls.length.should.be.below 20
        w.buildCalls.every((g) -> g.length <= MAX_GROUP).should.equal true
        w.events.filter((e) -> /WITH-TESTS-LEFT/.test(e)).length.should.equal 0
        # every build was deleted exactly once
        w.buildCalls.reduce(((a, g) -> a.concat(g)), []).length.should.equal 60
        done()

    it 'handles one huge build next to small ones without deleting a build record early', (done) ->
      w = makeWorld()
      w.addTests('big', 900); w.addTests('s1', 5); w.addTests('s2', 5)
      job = w.addJob({ build_ids: ['big', 's1', 's2'] })
      runner(w).runJob job, ->
        job.status.should.equal 'done'
        job.deleted_tests.should.equal 910
        w.events.filter((e) -> /WITH-TESTS-LEFT/.test(e)).length.should.equal 0
        w.tests.length.should.equal 0
        done()

    it 'removes a build that has no tests', (done) ->
      w = makeWorld()
      w.builds['empty'] = true
      job = w.addJob({ build_ids: ['empty'] })
      runner(w).runJob job, ->
        job.status.should.equal 'done'
        job.builds_deleted.should.equal 1
        Object.keys(w.builds).length.should.equal 0
        done()

    it 'grows the batch while the database is fast and shrinks it when it is slow', (done) ->
      # first batches take 100 ms (fast), then 4000 ms (slow)
      w = makeWorld({ cost: (n) -> if n <= 3 then 100 else 4000 })
      w.addTests('b1', 3000)
      job = w.addJob({ build_ids: ['b1'] })
      runner(w).runJob job, ->
        w.limits[0].should.equal START_BATCH
        w.limits[1].should.be.above w.limits[0]
        w.limits[2].should.be.above w.limits[1]
        # after the slow batch the next one is smaller than the one before
        i = w.limits.indexOf(Math.max.apply(null, w.limits.slice(0, 4)))
        w.limits[i + 1].should.be.below w.limits[i]
        w.limits.every((n) -> n >= MIN_BATCH and n <= MAX_BATCH).should.equal true
        done()

    it 'marks the job slow and drops to the smallest batch when one batch takes over the slow limit', (done) ->
      w = makeWorld({ cost: -> SLOW_MS + 500 })
      w.addTests('b1', 300)
      job = w.addJob({ build_ids: ['b1'] })
      runner(w).runJob job, ->
        job.slow.should.equal true
        w.limits[1].should.equal MIN_BATCH
        job.max_batch_ms.should.be.above SLOW_MS
        done()

    it 'records batches, time and the speed of the database', (done) ->
      w = makeWorld({ cost: -> 500 })
      w.addTests('b1', 100)
      job = w.addJob({ build_ids: ['b1'] })
      runner(w).runJob job, ->
        job.batches.should.equal 1
        job.total_batch_ms.should.equal 500
        view = toView(job)
        view.deleted_tests.should.equal 100
        view.avg_batch_ms.should.equal 500
        view.tests_per_second.should.equal 200
        done()

    it 'stops before the next batch when a cancel is requested, and keeps what is left', (done) ->
      w = makeWorld()
      w.addTests('b1', 500)
      w.addTests('b2', 50)
      job = w.addJob({ build_ids: ['b1', 'b2'] })
      # the user clicks Cancel while the first batch runs
      origDelete = w.Test.deleteMany
      w.Test.deleteMany = (q) -> job.cancel_requested = true; origDelete(q)
      runner(w).runJob job, ->
        job.status.should.equal 'cancelled'
        job.deleted_tests.should.equal 100
        w.tests.length.should.equal 450
        w.builds.b1.should.equal true
        w.builds.b2.should.equal true
        done()

    it 'fails the job and keeps the build record when a delete errors', (done) ->
      w = makeWorld()
      w.addTests('b1', 50)
      w.failDelete = true
      job = w.addJob({ build_ids: ['b1'] })
      runner(w).runJob job, ->
        job.status.should.equal 'failed'
        job.error.should.match /delete failed/
        w.builds.b1.should.equal true
        w.tests.length.should.equal 50
        done()

    it 'stops quietly and leaves the job alone when another worker owns the lease', (done) ->
      w = makeWorld()
      w.addTests('b1', 500)
      job = w.addJob({ build_ids: ['b1'] })
      origDelete = w.Test.deleteMany
      w.Test.deleteMany = (q) -> job.owner = 'w2'; origDelete(q)
      runner(w).runJob job, ->
        job.status.should.equal 'running'
        job.owner.should.equal 'w2'
        # one batch only: after the lost lease nothing more is deleted
        w.tests.length.should.equal 400
        done()

    it 'continues from the saved cursor and the tests that are left of the current build', (done) ->
      w = makeWorld()
      w.addTests('b2', 40)           # b1 is already gone; b2 is half done
      job = w.addJob({ build_ids: ['b1', 'b2'], cursor: 1, builds_deleted: 1, deleted_tests: 60, batches: 2, total_batch_ms: 200 })
      runner(w).runJob job, ->
        job.status.should.equal 'done'
        job.builds_deleted.should.equal 2
        job.deleted_tests.should.equal 100
        job.batches.should.equal 3
        done()

    it 'calls onFinished once with the closed job', (done) ->
      w = makeWorld()
      w.addTests('b1', 10)
      calls = []
      job = w.addJob({ build_ids: ['b1'] })
      runner(w, { onFinished: (j) -> calls.push(j.status) }).runJob job, ->
        calls.should.deep.equal ['done']
        done()

    it 'does not run the same job twice in one process', (done) ->
      w = makeWorld()
      w.addTests('b1', 10)
      job = w.addJob({ build_ids: ['b1'] })
      r = runner(w)
      r.runJob job, -> done()
      r.runJob job, -> # the second call returns at once without starting a second loop

  describe 'adopt', ->

    it 'takes over a running job whose lease has expired and finishes it', (done) ->
      w = makeWorld()
      w.addTests('b1', 30)
      job = w.addJob({ build_ids: ['b1'], owner: 'dead-worker', locked_until: new Date(w.clock - 1000) })
      runner(w).adopt ->
        job.status.should.equal 'done'
        w.tests.length.should.equal 0
        done()

    it 'takes over a running job that has no lease at all', (done) ->
      w = makeWorld()
      w.addTests('b1', 30)
      job = w.addJob({ build_ids: ['b1'], owner: null, locked_until: null })
      runner(w).adopt ->
        job.status.should.equal 'done'
        done()

    it 'leaves a job alone while another worker holds a live lease', (done) ->
      w = makeWorld()
      w.addTests('b1', 30)
      job = w.addJob({ build_ids: ['b1'], owner: 'w2', locked_until: new Date(w.clock + 60000) })
      runner(w).adopt ->
        job.status.should.equal 'running'
        w.tests.length.should.equal 30
        done()

    it 'never takes over a data-retention job: only manual purges are continued here', (done) ->
      w = makeWorld()
      w.addTests('b1', 30)
      job = w.addJob({ build_ids: ['b1'], source: 'retention', owner: 'dead-worker', locked_until: new Date(w.clock - 1000) })
      runner(w).adopt ->
        job.status.should.equal 'running'
        w.tests.length.should.equal 30
        done()

    it 'ignores finished jobs', (done) ->
      w = makeWorld()
      w.addJob({ status: 'done', owner: null, locked_until: null })
      runner(w).adopt -> done()

  describe 'helpers', ->

    it 'stableKey gives the same text for the same lane whatever the field order', ->
      stableKey({ product: 'A', type: 'UI', team: null }).should.equal stableKey({ team: null, type: 'UI', product: 'A' })
      stableKey({ product: 'A' }).should.not.equal stableKey({ product: 'B' })
      stableKey({ extras: { a: 1, b: 2 } }).should.equal stableKey({ extras: { b: 2, a: 1 } })

    it 'nextBatchSize grows when fast, shrinks when slow and stays inside its limits', ->
      nextBatchSize(100, 100).should.equal 200
      nextBatchSize(100, 2000).should.equal 50
      nextBatchSize(100, 1000).should.equal 100
      nextBatchSize(MAX_BATCH, 10).should.equal MAX_BATCH
      nextBatchSize(MIN_BATCH, 5000).should.equal MIN_BATCH
      nextBatchSize(500, SLOW_MS + 1).should.equal MIN_BATCH

    it 'toView hides the list of build ids and handles a job with no batches yet', ->
      v = toView({ _id: 'x', status: 'running', build_ids: ['a', 'b'], total_builds: 2, started_at: new Date() })
      v.should.not.have.property 'build_ids'
      v.id.should.equal 'x'
      should.equal v.avg_batch_ms, null
      should.equal v.tests_per_second, null
      should.equal v.total_tests, null

# The real mongoose model, checked without a database: a fake model would not catch a schema mistake.
describe 'purge_runner, kind strip_steps', ->
  strip = (w, fields) -> w.addJob(Object.assign({ kind: 'strip_steps' }, fields))

  it 'takes the steps out of the tests and marks the builds; no test row and no build record goes', (done) ->
    w = makeWorld()
    w.addTests('b1', 250); w.addTests('b2', 30)
    job = strip(w, { build_ids: ['b1', 'b2'], total_builds: 2 })
    runner(w).runJob job, ->
      job.status.should.equal 'done'
      job.builds_deleted.should.equal 2
      job.deleted_tests.should.equal 280
      w.tests.length.should.equal 280
      w.tests.every((t) -> t.steps is false).should.equal true
      Object.keys(w.builds).length.should.equal 2
      Object.keys(w.marked).sort().should.deep.equal ['b1', 'b2']
      w.events.filter((e) -> /WITH-STEPS-LEFT/.test(e)).length.should.equal 0
      w.events.every((e) -> /^(strip|marked):/.test(e)).should.equal true
      done()

  it 'a build whose tests have no steps is marked at once, with no batch', (done) ->
    w = makeWorld()
    w.addTests('b1', 40)
    t.steps = false for t in w.tests
    job = strip(w, { build_ids: ['b1'], total_builds: 1 })
    runner(w).runJob job, ->
      job.status.should.equal 'done'
      job.deleted_tests.should.equal 0
      job.batches.should.equal 0
      Object.keys(w.marked).should.deep.equal ['b1']
      done()

  it 'a job that was stopped goes on where it was and does not count a test twice', (done) ->
    w = makeWorld({ cost: -> 50 })
    w.addTests('b1', 300)
    # an earlier worker already stripped 100 tests of b1 and died before it marked the build
    t.steps = false for t in w.tests.slice(0, 100)
    job = strip(w, { build_ids: ['b1'], total_builds: 1, deleted_tests: 100, batches: 1 })
    runner(w).runJob job, ->
      job.status.should.equal 'done'
      job.deleted_tests.should.equal 300
      w.tests.every((t) -> t.steps is false).should.equal true
      done()

  it 'an error stops the job as failed and marks no build', (done) ->
    w = makeWorld()
    w.addTests('b1', 50)
    w.failStrip = true
    job = strip(w, { build_ids: ['b1'], total_builds: 1 })
    runner(w).runJob job, ->
      job.status.should.equal 'failed'
      job.error.should.match /strip failed/
      Object.keys(w.marked).length.should.equal 0
      done()

  it 'Cancel is seen after the batch in hand; what was stripped stays stripped', (done) ->
    w = makeWorld({ cost: -> 50 })
    w.addTests('b1', 400)
    job = strip(w, { build_ids: ['b1'], total_builds: 1 })
    r = runner(w, { sleep: ((ms, cb) -> job.cancel_requested = true; setImmediate(cb)) })
    r.runJob job, ->
      job.status.should.equal 'cancelled'
      stripped = w.tests.filter((t) -> t.steps is false).length
      (stripped > 0 and stripped < 400).should.equal true
      Object.keys(w.marked).length.should.equal 0
      done()

  it 'the view says which kind of job it is', ->
    toView({ _id: 'x', kind: 'strip_steps', until: new Date(0) }).kind.should.equal 'strip_steps'
    toView({ _id: 'x' }).kind.should.equal 'purge'

describe 'PurgeJob model', ->
  PurgeJob = require('../../src/models/purge_job')

  it 'accepts the document the purge route builds, keeping product and type of each lane touched', ->
    job = new PurgeJob({
      source: 'manual', product: 'SANDBOX', type: 'API', lane: { product: 'SANDBOX', type: 'API', team: null }, lane_key: 'k',
      lanes_touched: [{ product: 'SANDBOX', type: 'API' }, { product: 'Shop', type: 'ui' }],
      build_ids: ['a'.repeat(24), 'b'.repeat(24)], total_builds: 2, total_tests: 1457,
      started_by: 'c'.repeat(24), started_by_name: 'alice', owner: 'w1', locked_until: new Date()
    })
    should.not.exist job.validateSync()
    job.type.should.equal 'API'
    job.lanes_touched.length.should.equal 2
    job.lanes_touched[0].product.should.equal 'SANDBOX'
    job.lanes_touched[1].type.should.equal 'ui'
    job.status.should.equal 'running'
    job.cursor.should.equal 0

  it 'rejects an unknown status and an unknown source', ->
    err = new PurgeJob({ status: 'paused', source: 'other' }).validateSync()
    should.exist err.errors.status
    should.exist err.errors.source
