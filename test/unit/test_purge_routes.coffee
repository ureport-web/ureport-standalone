chai   = require('chai')
chai.use(require('chai-http'))
should = chai.should()
express = require('express')

# Route tests without a database: the models and the audit helper are replaced in the require cache
# before the build router loads (same approach as test_account_routes). The runner is real, but the
# fake PurgeJob never reports a running job to adopt, so nothing is deleted here.
process.env.NODE_ENV = 'test'
stubbed = []
stub = (modulePath, exports) ->
  resolved = require.resolve(modulePath)
  stubbed.push { resolved: resolved, previous: require.cache[resolved] }
  require.cache[resolved] = { id: resolved, filename: resolved, loaded: true, exports: exports }
restoreStubs = ->
  for s in stubbed
    if s.previous then require.cache[s.resolved] = s.previous else delete require.cache[s.resolved]

jobs = []
audits = []
runnerStarted = []
builds = [{ _id: 'a'.repeat(24), product: 'P', type: 'UI' }, { _id: 'b'.repeat(24), product: 'P', type: 'UI' }]
keptBuilds = []        # what the fake answers when the route looks for kept builds
keepUpdates = []       # { id, update } for every keep or release
bulkUpdates = []
buildFinds = []        # the filter of every Build.find

query = (result) ->
  chain =
    select: -> chain
    sort: -> chain
    limit: -> chain
    lean: -> chain
    exec: (cb) -> cb(null, if typeof result is 'function' then result() else result)
  chain

class FakeJob
  constructor: (fields) ->
    Object.assign(@, fields)
    @_id = "job#{jobs.length + 1}"
    @status = 'running'
    @deleted_tests = 0
    @builds_deleted = 0
  save: (cb) -> jobs.push(@); cb(null, @)
  toObject: -> Object.assign({}, @)

FakeJob.findOne = (q) -> query(-> jobs.filter((j) -> j.status is q.status and (q.lane_key is undefined or j.lane_key is q.lane_key) and (q.kind is undefined or j.kind is q.kind))[0] or null)
FakeJob.find = (q) -> query(-> jobs.filter((j) -> not q.status? or j.status is q.status))
FakeJob.findById = (id) -> query(-> jobs.filter((j) -> j._id is id)[0] or null)
FakeJob.findOneAndUpdate = (q, update) ->
  query(-> j = jobs.filter((x) -> x._id is q._id and x.status is q.status)[0]; (Object.assign(j, update.$set) if j); j or null)

stub('../../src/models/build', {
  find: ((q) -> buildFinds.push(q); query(-> if q and q['keep.at'] then keptBuilds else builds))
  findOne: ((q) -> query(-> if q and q['keep.at'] then (keptBuilds[0] or null) else builds[0]))
  countDocuments: (-> query(1))
  findOneAndUpdate: ((q, update) -> query(->
    keepUpdates.push({ id: q._id, update: update })
    if q._id is 'f'.repeat(24) then null
    else if update.$set then { _id: q._id, product: 'P', type: 'UI', keep: update.$set.keep }
    else { _id: q._id, product: 'P', type: 'UI' }))
  updateMany: ((q, update) -> query(-> bulkUpdates.push({ ids: q._id.$in, update: update }); { nModified: q._id.$in.length }))
})
stub('../../src/models/test', {})
stub('../../src/models/purge_job', FakeJob)
stub('../../src/models/audit', class FakeAudit then save: (cb) -> cb?())
stub('../../src/models/setting', {})
stub('../../src/models/test_relation', {})
stub('../../src/models/user', {})
stub('../../src/models/quarantined_test', {})
stub('../../src/utils/register_audit', (req, res, type, action, entity, overrides) -> audits.push({ type: type, action: action, overrides: overrides }))

runner = require('../../src/utils/purge_runner')
realCreate = runner.createPurgeRunner
runner.createPurgeRunner = (deps) ->
  r = realCreate(deps)
  r.start = (job) -> runnerStarted.push(job._id)
  r

resolved = require.resolve('../../src/routes/build')
delete require.cache[resolved]
buildRouter = require('../../src/routes/build')
runner.createPurgeRunner = realCreate
restoreStubs()

makeApp = (role = 'admin') ->
  app = express()
  app.use(express.json())
  app.use (req, res, next) ->
    req.isAuthenticated = -> true
    req.user = { _id: 'u1', username: 'alice', role: role }
    next()
  app.use('/api/build', buildRouter)
  app

IDS = ['a'.repeat(24), 'b'.repeat(24)]

# the chai-http request is thenable, and mocha refuses a test that takes done and also returns one
itc = (name, fn) -> it name, (done) -> fn(done); undefined

describe 'build purge routes', ->

  beforeEach ->
    jobs.length = 0
    audits.length = 0
    runnerStarted.length = 0
    keptBuilds.length = 0
    keepUpdates.length = 0
    bulkUpdates.length = 0
    buildFinds.length = 0

  describe 'POST /api/build/purge', ->

    itc 'queues a job and answers 202 with the job, without the build ids', (done) ->
      chai.request(makeApp()).post('/api/build/purge').send({ builds: IDS, lane: { product: 'P', type: 'UI' }, total_tests: 1234 }).end (err, res) ->
        res.status.should.equal 202
        res.body.job.status.should.equal 'running'
        res.body.job.total_builds.should.equal 2
        res.body.job.total_tests.should.equal 1234
        res.body.job.product.should.equal 'P'
        res.body.job.should.not.have.property 'build_ids'
        jobs.length.should.equal 1
        jobs[0].started_by_name.should.equal 'alice'
        jobs[0].lanes_touched.should.deep.equal [{ product: 'P', type: 'UI' }]
        runnerStarted.should.deep.equal [jobs[0]._id]
        audits[0].type.should.equal 'BUILD_PURGE'
        done()

    itc 'refuses a body without a list of build ids', (done) ->
      chai.request(makeApp()).post('/api/build/purge').send({}).end (err, res) ->
        res.status.should.equal 400
        jobs.length.should.equal 0
        done()

    itc 'refuses ids that are not object ids', (done) ->
      chai.request(makeApp()).post('/api/build/purge').send({ builds: ['nope'] }).end (err, res) ->
        res.status.should.equal 400
        done()

    itc 'answers 409 when a purge of the same lane is already running', (done) ->
      app = makeApp()
      lane = { product: 'P', type: 'UI', team: null }
      chai.request(app).post('/api/build/purge').send({ builds: IDS, lane: lane }).end (err, res) ->
        res.status.should.equal 202
        # same lane, fields in another order
        chai.request(app).post('/api/build/purge').send({ builds: IDS, lane: { team: null, type: 'UI', product: 'P' } }).end (err2, res2) ->
          res2.status.should.equal 409
          res2.body.error.should.match /already running/
          res2.body.job.status.should.equal 'running'
          jobs.length.should.equal 1
          done()

    itc 'allows a purge of another lane at the same time', (done) ->
      app = makeApp()
      chai.request(app).post('/api/build/purge').send({ builds: IDS, lane: { product: 'P', type: 'UI' } }).end ->
        chai.request(app).post('/api/build/purge').send({ builds: IDS, lane: { product: 'P', type: 'API' } }).end (err, res) ->
          res.status.should.equal 202
          jobs.length.should.equal 2
          done()

    itc 'does not check for a running purge when no lane is sent (purge by date)', (done) ->
      app = makeApp()
      chai.request(app).post('/api/build/purge').send({ builds: IDS }).end ->
        chai.request(app).post('/api/build/purge').send({ builds: IDS }).end (err, res) ->
          res.status.should.equal 202
          done()

    itc 'is not allowed for a viewer', (done) ->
      chai.request(makeApp('viewer')).post('/api/build/purge').send({ builds: IDS }).end (err, res) ->
        res.status.should.equal 403
        jobs.length.should.equal 0
        done()

  describe 'GET /api/build/purge/jobs', ->

    itc 'lists the jobs and filters them by status', (done) ->
      app = makeApp()
      chai.request(app).post('/api/build/purge').send({ builds: IDS, lane: { product: 'P' } }).end ->
        chai.request(app).get('/api/build/purge/jobs?status=running').end (err, res) ->
          res.status.should.equal 200
          res.body.jobs.length.should.equal 1
          res.body.jobs[0].status.should.equal 'running'
          done()

    itc 'a viewer may read the progress', (done) ->
      chai.request(makeApp('viewer')).get('/api/build/purge/jobs').end (err, res) ->
        res.status.should.equal 200
        done()

  describe 'GET /api/build/purge/jobs/:id', ->

    itc 'answers 404 for an unknown id and for a bad id', (done) ->
      app = makeApp()
      chai.request(app).get('/api/build/purge/jobs/' + 'c'.repeat(24)).end (err, res) ->
        res.status.should.equal 404
        chai.request(app).get('/api/build/purge/jobs/not-an-id').end (err2, res2) ->
          res2.status.should.equal 404
          done()

  describe 'POST /api/build/purge/jobs/:id/cancel', ->

    itc 'sets the cancel flag on a running job', (done) ->
      app = makeApp()
      chai.request(app).post('/api/build/purge').send({ builds: IDS }).end ->
        jobs[0]._id = 'c'.repeat(24)
        chai.request(app).post("/api/build/purge/jobs/#{'c'.repeat(24)}/cancel").end (err, res) ->
          res.status.should.equal 200
          res.body.cancel_requested.should.equal true
          done()

    itc 'answers 409 for a job that is not running', (done) ->
      app = makeApp()
      chai.request(app).post('/api/build/purge').send({ builds: IDS }).end ->
        jobs[0]._id = 'd'.repeat(24)
        jobs[0].status = 'done'
        chai.request(app).post("/api/build/purge/jobs/#{'d'.repeat(24)}/cancel").end (err, res) ->
          res.status.should.equal 409
          done()

    itc 'is not allowed for a viewer', (done) ->
      chai.request(makeApp('viewer')).post("/api/build/purge/jobs/#{'e'.repeat(24)}/cancel").end (err, res) ->
        res.status.should.equal 403
        done()


  describe 'kept builds', ->

    itc 'purge refuses a request that contains a kept build, and starts nothing', (done) ->
      keptBuilds.push({ _id: 'a'.repeat(24) })
      chai.request(makeApp()).post('/api/build/purge').send({ builds: IDS }).end (err, res) ->
        res.status.should.equal 409
        res.body.error.should.match /kept/
        res.body.kept.should.deep.equal ['a'.repeat(24)]
        jobs.length.should.equal 0
        runnerStarted.length.should.equal 0
        done()

    itc 'deleting one kept build is refused', (done) ->
      keptBuilds.push({ _id: 'a'.repeat(24) })
      chai.request(makeApp()).delete('/api/build/' + 'a'.repeat(24)).end (err, res) ->
        res.status.should.equal 409
        res.body.error.should.match /kept/
        done()

  describe 'PUT /api/build/:id/keep', ->

    itc 'keeps a build: by, name, time and note; answers with the keep record', (done) ->
      chai.request(makeApp('operator')).put("/api/build/#{'a'.repeat(24)}/keep").send({ keep: true, note: '  2026.12 release candidate  ' }).end (err, res) ->
        res.status.should.equal 200
        res.body.keep.note.should.equal '2026.12 release candidate'
        res.body.keep.by_name.should.equal 'alice'
        should.exist res.body.keep.at
        keepUpdates[0].update.$set.keep.by.should.equal 'u1'
        audits[0].type.should.equal 'BUILD_KEEP'
        audits[0].overrides.product.should.equal 'P'
        done()

    itc 'cuts a very long note to 500 characters', (done) ->
      chai.request(makeApp()).put("/api/build/#{'a'.repeat(24)}/keep").send({ keep: true, note: 'x'.repeat(900) }).end (err, res) ->
        res.body.keep.note.length.should.equal 500
        done()

    itc 'releases a build: the keep record is removed', (done) ->
      chai.request(makeApp()).put("/api/build/#{'a'.repeat(24)}/keep").send({ keep: false }).end (err, res) ->
        res.status.should.equal 200
        should.equal res.body.keep, null
        keepUpdates[0].update.should.deep.equal { $unset: { keep: '' } }
        audits[0].type.should.equal 'BUILD_RELEASE'
        done()

    itc 'answers 400 when keep is not true or false', (done) ->
      chai.request(makeApp()).put("/api/build/#{'a'.repeat(24)}/keep").send({ keep: 'yes' }).end (err, res) ->
        res.status.should.equal 400
        keepUpdates.length.should.equal 0
        done()

    itc 'answers 404 for an unknown build and for a bad id', (done) ->
      app = makeApp()
      chai.request(app).put("/api/build/#{'f'.repeat(24)}/keep").send({ keep: true }).end (err, res) ->
        res.status.should.equal 404
        chai.request(app).put('/api/build/not-an-id/keep').send({ keep: true }).end (err2, res2) ->
          res2.status.should.equal 404
          done()

    itc 'is not allowed for a viewer', (done) ->
      chai.request(makeApp('viewer')).put("/api/build/#{'a'.repeat(24)}/keep").send({ keep: true }).end (err, res) ->
        res.status.should.equal 403
        keepUpdates.length.should.equal 0
        done()

  describe 'POST /api/build/keep (bulk)', ->

    itc 'keeps several builds with one update and one audit entry', (done) ->
      chai.request(makeApp()).post('/api/build/keep').send({ builds: IDS, keep: true, note: 'sprint 42' }).end (err, res) ->
        res.status.should.equal 200
        res.body.should.deep.equal { updated: 2, requested: 2 }
        bulkUpdates.length.should.equal 1
        bulkUpdates[0].update.$set.keep.note.should.equal 'sprint 42'
        audits.length.should.equal 1
        done()

    itc 'refuses an empty list, a bad id and more than 1000 builds', (done) ->
      app = makeApp()
      chai.request(app).post('/api/build/keep').send({ builds: [], keep: true }).end (e1, r1) ->
        r1.status.should.equal 400
        chai.request(app).post('/api/build/keep').send({ builds: ['nope'], keep: true }).end (e2, r2) ->
          r2.status.should.equal 400
          chai.request(app).post('/api/build/keep').send({ builds: ('a'.repeat(24) for i in [0..1000]), keep: true }).end (e3, r3) ->
            r3.status.should.equal 400
            bulkUpdates.length.should.equal 0
            done()

    itc 'is not allowed for a viewer', (done) ->
      chai.request(makeApp('viewer')).post('/api/build/keep').send({ builds: IDS, keep: true }).end (err, res) ->
        res.status.should.equal 403
        done()

  describe 'POST /api/build/purge/strip-steps', ->

    itc 'queues a strip_steps job for the builds before the date, and answers 202', (done) ->
      chai.request(makeApp()).post('/api/build/purge/strip-steps').send({ untilDate: '2026-01-01T00:00:00.000Z' }).end (err, res) ->
        res.status.should.equal 202
        res.body.job.kind.should.equal 'strip_steps'
        res.body.job.total_builds.should.equal 2
        res.body.job.should.not.have.property 'build_ids'
        jobs.length.should.equal 1
        jobs[0].kind.should.equal 'strip_steps'
        jobs[0].until.toISOString().should.equal '2026-01-01T00:00:00.000Z'
        jobs[0].build_ids.length.should.equal 2
        runnerStarted.should.deep.equal [jobs[0]._id]
        audits[0].type.should.equal 'BUILD_PURGE'
        audits[0].action.should.match /Strip steps/
        done()

    itc 'leaves out kept builds, builds whose steps or tests are already gone', (done) ->
      chai.request(makeApp()).post('/api/build/purge/strip-steps').send({ untilDate: '2026-01-01' }).end (err, res) ->
        q = buildFinds[buildFinds.length - 1]
        should.equal q['keep.at'], null
        should.equal q.steps_removed_at, null
        should.equal q.tests_removed_at, null
        q.start_time.$lt.should.be.instanceof Date
        done()

    itc 'needs a date, and a real one', (done) ->
      app = makeApp()
      chai.request(app).post('/api/build/purge/strip-steps').send({}).end (err, res) ->
        res.status.should.equal 400
        chai.request(app).post('/api/build/purge/strip-steps').send({ untilDate: 'nope' }).end (err2, res2) ->
          res2.status.should.equal 400
          jobs.length.should.equal 0
          done()

    itc 'answers 409 with the job when steps are already being removed', (done) ->
      app = makeApp()
      chai.request(app).post('/api/build/purge/strip-steps').send({ untilDate: '2026-01-01' }).end (err, res) ->
        chai.request(app).post('/api/build/purge/strip-steps').send({ untilDate: '2026-01-01' }).end (err2, res2) ->
          res2.status.should.equal 409
          res2.body.job.kind.should.equal 'strip_steps'
          jobs.length.should.equal 1
          done()

    itc 'is for admins only', (done) ->
      chai.request(makeApp('operator')).post('/api/build/purge/strip-steps').send({ untilDate: '2026-01-01' }).end (err, res) ->
        res.status.should.equal 403
        jobs.length.should.equal 0
        done()

