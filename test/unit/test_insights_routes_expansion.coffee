chai = require('chai')
chai.use(require('chai-http'))
chai.should()
express = require('express')
{ setCachedState, invalidateCache } = require('../../src/utils/license')

# Route tests without a database for speed, flaky, ai-accuracy and group_by: the models are replaced in the
# require cache before the service and router load. Each fake keeps the queries it was asked.
stubbed = []
stub = (modulePath, exports) ->
  resolved = require.resolve(modulePath)
  stubbed.push { resolved: resolved, previous: require.cache[resolved] }
  require.cache[resolved] = { id: resolved, filename: resolved, loaded: true, exports: exports }
fresh = (modulePath) ->
  resolved = require.resolve(modulePath)
  stubbed.push { resolved: resolved, previous: require.cache[resolved] }
  delete require.cache[resolved]
  require(modulePath)
restoreStubs = ->
  for s in stubbed
    if s.previous then require.cache[s.resolved] = s.previous else delete require.cache[s.resolved]

data = { live: [], history: [], triage: [], assignment: [], relation: [], build: [], test: [], quarantine: [], ai: [], user: [], histogram: [], counts: [], retry: [], names: {} }
queries = { live: [], relation: [], build: [], test: [], ai: [], name: [] }

fakeModel = (name, rows, queryKey = name) ->
  find: (query) ->
    queries[queryKey]?.push query
    chain =
      select: -> chain
      sort: (order) -> aiSorts.push(order); chain
      limit: -> chain
      lean: -> chain
      exec: (cb) -> cb(null, rows(query))
    chain

stub('../../src/models/quarantined_test', fakeModel('live', ((q) -> if q.uid then data.quarantine else data.live)))
stub('../../src/models/quarantine_history', fakeModel('history', -> data.history))
stub('../../src/models/investigated_test', fakeModel('triage', -> data.triage))
stub('../../src/models/assignment', fakeModel('assignment', -> data.assignment))
stub('../../src/models/user', fakeModel('user', -> data.user))
stub('../../src/models/test_relation', fakeModel('relation', -> data.relation))
stub('../../src/models/build', fakeModel('build', -> data.build))
# Test is read with aggregates (speed: duration histogram per test; flaky: run and fail counts) and, for the
# runs of the flaky candidates and the names, with find / findOne
aiSorts = []
aggregates = []
stub('../../src/models/test', {
  find: (query) ->
    queries.test.push query
    chain = { select: (-> chain), lean: (-> chain), exec: (cb) -> cb(null, data.test) }
    chain
  findOne: (query) ->
    queries.name.push query
    chain = { select: (-> chain), lean: (-> chain), exec: (cb) -> cb(null, data.names[query.uid] and { name: data.names[query.uid] }) }
    chain
  aggregate: (pipeline) ->
    aggregates.push pipeline
    # the retry read is the one whose first stage matches on $or (first attempts and retries of a build)
    { exec: (cb) ->
      return cb(data.retryError) if pipeline[0].$match.$or? and data.retryError
      cb(null, if pipeline[0].$match.$or? then data.retry else if pipeline[3]? then data.histogram else data.counts) }
})
stub('../../src/models/ai_analysis', fakeModel('ai', -> data.ai))
fresh('../../src/utils/insights_service')
router = fresh('../../src/routes/insights')
restoreStubs()
# the service holds the fakes now; take it out of the cache so no other test file gets it
delete require.cache[require.resolve('../../src/utils/insights_service')]

app = ->
  a = express()
  a.use('/api/insights', router)
  a.use (err, req, res, next) -> res.status(500).json({ message: err.message })
  a
get = (path) ->
  req = chai.request(app()).get(path)
  then: (ok, fail) ->
    new Promise((resolve) -> req.end (err, res) -> resolve(err?.response or res)).then(ok, fail)

setLicense = (isCommunity, features = []) ->
  setCachedState { valid: true, plan: (if isCommunity then 'community' else 'business'), features: features, isCommunity: isCommunity }

period = 'since=2026-03-08&until=2026-03-15'
at = (d) -> new Date("2026-03-#{if d < 10 then '0' + d else d}T10:00:00Z")

describe 'insights routes: speed, flaky, ai-accuracy, group_by', ->

  beforeEach ->
    setLicense(false, ['auto-triage'])
    data = { live: [], history: [], triage: [], assignment: [], relation: [], build: [], test: [], quarantine: [], ai: [], user: [], histogram: [], counts: [], retry: [], names: {} }
    queries = { live: [], relation: [], build: [], test: [], ai: [], name: [] }
    aggregates = []
  after -> invalidateCache()

  describe 'group_by', ->
    it 'adds byGroup to quarantine only when asked, from the relations of the rows it loaded', ->
      data.live = [
        { _id: 'a', uid: 'a', product: 'shop', type: 'ui', is_active: true, cycle: 1, quarantined_at: at(10) }
        { _id: 'b', uid: 'b', product: 'shop', type: 'ui', is_active: true, cycle: 1, quarantined_at: at(1) }
      ]
      data.relation = [{ uid: 'a', product: 'shop', type: 'ui', teams: [{ name: 'Checkout' }] }]
      get("/api/insights/quarantine?#{period}").then (res) ->
        res.body.should.not.have.property 'byGroup'
        queries.relation.length.should.equal 0
        get("/api/insights/quarantine?#{period}&group_by=team")
      .then (res) ->
        res.body.byGroup.should.eql { by: 'team', rows: [{ group: 'Checkout', current: 1, inPeriod: 1 }, { group: '(none)', current: 1, inPeriod: 0 }] }
        queries.relation[0].uid.$in.sort().should.eql ['a', 'b']

    it 'ignores a group_by it does not know', ->
      get("/api/insights/assignment?#{period}&group_by=owner").then (res) ->
        res.status.should.equal 200
        res.body.should.not.have.property 'byGroup'

    it 'counts open and assigned for assignment, and triaged for triage', ->
      data.assignment = [{ _id: 'x', uid: 'a', product: 'shop', type: 'ui', username: 'al', state: 'OPEN', assign_at: at(10) }]
      data.triage = [{ _id: 't', uid: 'a', product: 'shop', type: 'ui', caused_by: 'x', create_at: at(9), is_auto_triaged: true }]
      data.relation = [{ uid: 'a', product: 'shop', type: 'ui', components: ['Cart'] }]
      get("/api/insights/assignment?#{period}&group_by=component").then (res) ->
        res.body.byGroup.rows.should.eql [{ group: 'Cart', current: 1, inPeriod: 1 }]
        get("/api/insights/triage?#{period}&group_by=component")
      .then (res) ->
        res.body.byGroup.rows.should.eql [{ group: 'Cart', current: 1, inPeriod: 1 }]

  describe 'speed', ->
    it 'aggregates a duration histogram per lane and day in the database, and looks up the names of the listed tests only', ->
      data.build = [
        { _id: 'b1', product: 'shop', type: 'ui', start_time: at(10) }
        { _id: 'b2', product: 'shop', type: 'ui', start_time: at(10) }
        { _id: 'b3', product: 'shop', type: 'api', start_time: at(11) }
      ]
      # bin 142 is about 1.0s: 3 runs of one test in every bucket
      day = Math.floor(at(10).getTime() / 86400000)
      data.histogram = [{ _id: { uid: 'a', day: day, side: 1, bin: 142 }, n: 3 }]
      data.names = { a: 'a test' }
      get("/api/insights/speed?#{period}&tz_offset=0").then (res) ->
        res.status.should.equal 200
        res.body.period.since.should.equal '2026-03-08T00:00:00.000Z'
        # one aggregate per lane (and 500 builds), not per day: shop/ui (b1 and b2 together) and shop/api
        aggregates.length.should.equal 2
        aggregates[0][0].$match.build.$in.length.should.be.oneOf [1, 2]
        aggregates[0][0].$match.is_rerun.should.equal false
        # the runs are held to the window by their own start time, and day and period come from it too
        aggregates[0][0].$match.start_time.$gte.toISOString().should.equal '2026-03-01T00:00:00.000Z'
        aggregates[0][0].$match.start_time.$lte.toISOString().should.equal '2026-03-15T00:00:00.000Z'
        aggregates[0][1].$project.side.$cond[0].$gte[1].toISOString().should.equal '2026-03-08T00:00:00.000Z'
        JSON.stringify(aggregates[0][3].$group._id.day).should.contain '86400000'
        res.body.runsMeasured.should.equal 6
        res.body.truncated.should.equal false
        res.body.slowest[0].name.should.equal 'a test'
        queries.name.map((q) -> q.uid).should.eql ['a']
        # one period back: since 2026-03-01
        queries.build[0].start_time.$gte.toISOString().should.equal '2026-03-01T00:00:00.000Z'
        queries.build[0].is_archive.should.eql { $ne: true }

    it 'shifts the days by the viewer time zone', ->
      data.build = [{ _id: 'b1', product: 'shop', type: 'ui', start_time: at(10) }]
      get("/api/insights/speed?#{period}&tz_offset=300").then (res) ->
        # the pipeline subtracts the offset (300 minutes = 18000000 ms) from the start time before it takes the day
        JSON.stringify(aggregates[0][1].$project.t).should.contain '18000000'

    it 'falls back to the uid when a name is missing', ->
      data.build = [{ _id: 'b1', product: 'shop', type: 'ui', start_time: at(10) }]
      data.histogram = [{ _id: { uid: 'orphan', day: 20522, side: 1, bin: 142 }, n: 1 }]
      get("/api/insights/speed?#{period}").then (res) -> res.body.slowest[0].name.should.equal 'orphan'

    it 'refuses more than a month on a community licence', ->
      setLicense(true)
      get('/api/insights/speed?since=2026-01-01&until=2026-03-15').then (res) -> res.status.should.equal 403

  describe 'flaky', ->
    it 'counts runs and fails in the database first, then reads the runs of the candidate tests only', ->
      data.build = ({ _id: "b#{i}", product: 'shop', type: 'ui', start_time: at(8 + i) } for i in [1..6])
      data.counts = [{ _id: 'a', runs: 6, fails: 3 }, { _id: 'steady', runs: 6, fails: 0 }, { _id: 'few', runs: 2, fails: 1 }]
      data.test = ({ uid: 'a', build: "b#{i}", status: (if i % 2 then 'PASS' else 'FAIL'), start_time: at(8 + i) } for i in [1..6])
      data.quarantine = [{ uid: 'a', product: 'shop', type: 'ui' }]
      data.names = { a: 'a test' }
      get("/api/insights/flaky?#{period}&product=shop").then (res) ->
        res.status.should.equal 200
        res.body.testsConsidered.should.equal 2
        res.body.flakyCount.should.equal 1
        res.body.truncated.should.equal false
        res.body.candidates[0].should.include { uid: 'a', name: 'a test', runs: 6, flips: 5, quarantined: true }
        aggregates.length.should.equal 2
        queries.test[0].uid.$in.should.eql ['a']
        queries.build[0].product.should.equal 'shop'
        queries.build[0].start_time.$gte.toISOString().should.equal '2026-03-08T00:00:00.000Z'

    it 'lists a test that fails its first attempt in every build and passes on a retry', ->
      data.build = ({ _id: "b#{i}", product: 'shop', type: 'ui', start_time: at(8 + i) } for i in [1..6])
      # 6 first attempts, all failed: a fail rate of 1, so no flip candidate; 4 builds were green after a retry
      data.counts = [{ _id: 'retry', runs: 6, fails: 6 }]
      data.retry = [{ _id: 'retry', builds: 4 }]
      data.quarantine = [{ uid: 'retry', product: 'shop', type: 'ui' }]
      data.names = { retry: 'retry test' }
      get("/api/insights/flaky?#{period}&product=shop").then (res) ->
        res.status.should.equal 200
        res.body.flakyCount.should.equal 0
        res.body.recoveredCount.should.equal 1
        res.body.recoveredByRetry[0].should.include { uid: 'retry', name: 'retry test', product: 'shop', type: 'ui', retryRecovered: 4, quarantined: true }
        retryReads = aggregates.filter (p) -> p[0].$match.$or?
        retryReads.length.should.equal 1
        retryReads[0][0].$match.build.$in.length.should.equal 6

    it 'still answers when the retry read fails: the list stays, the counts are zero', ->
      data.build = ({ _id: "b#{i}", product: 'shop', type: 'ui', start_time: at(8 + i) } for i in [1..6])
      data.counts = [{ _id: 'a', runs: 6, fails: 3 }]
      data.test = ({ uid: 'a', build: "b#{i}", status: (if i % 2 then 'PASS' else 'FAIL'), start_time: at(8 + i) } for i in [1..6])
      data.retryError = new Error('db down')
      get("/api/insights/flaky?#{period}&product=shop").then (res) ->
        res.status.should.equal 200
        res.body.candidates[0].retryRecovered.should.equal 0
        res.body.recoveredByRetry.should.eql []

    it 'refuses more than a month on a community licence', ->
      setLicense(true)
      get('/api/insights/flaky?since=2026-01-01&until=2026-03-15').then (res) -> res.status.should.equal 403

  describe 'ai-accuracy', ->
    it 'is refused without the auto-triage feature', ->
      setLicense(false, [])
      get("/api/insights/ai-accuracy?#{period}").then (res) -> res.status.should.equal 403

    it 'reads the newest analyses first, so a read over the row limit drops the oldest', ->
      aiSorts.length = 0
      data.ai = [{ product: 'shop', type: 'ui', result: { root_cause_category: 'Code Defect' } }]
      get("/api/insights/ai-accuracy?#{period}").then (res) ->
        res.status.should.equal 200
        aiSorts.should.eql [{ _id: -1 }]

    it 'says when the read stopped at the row limit', ->
      analysis = { product: 'shop', type: 'ui', result: { root_cause_category: 'Code Defect' }, human_caused_by: 'bug' }
      data.ai = (analysis for i in [0..50000])
      get("/api/insights/ai-accuracy?#{period}").then (res) ->
        res.body.truncated.should.equal true
        res.body.analyses.should.equal 50000

    it 'is not truncated below the row limit', ->
      data.ai = [{ product: 'shop', type: 'ui', result: { root_cause_category: 'Code Defect' } }]
      get("/api/insights/ai-accuracy?#{period}").then (res) -> res.body.truncated.should.equal false

    it 'reads analyses by created_at and lays category against human cause', ->
      data.ai = [
        { product: 'shop', type: 'ui', result: { root_cause_category: 'Code Defect' }, human_caused_by: 'bug' }
        { product: 'shop', type: 'ui', result: { root_cause_category: 'Code Defect' } }
      ]
      get("/api/insights/ai-accuracy?#{period}").then (res) ->
        res.status.should.equal 200
        [res.body.analyses, res.body.withHumanCause].should.eql [2, 1]
        res.body.grid.should.eql [{ category: 'Code Defect', human: 'bug', count: 1 }]
        queries.ai[0].created_at.$gte.toISOString().should.equal '2026-03-08T00:00:00.000Z'

  describe 'sampling', ->
    # 8 builds of one lane on one day: 3 are sampled unless exact is asked for
    manyBuilds = -> ({ _id: "m#{i}", product: 'shop', type: 'ui', start_time: new Date("2026-03-10T0#{i}:00:00Z") } for i in [0...8])

    it 'reads a sample of 3 builds per lane and day by default, and says so', ->
      data.build = manyBuilds()
      get("/api/insights/speed?#{period}").then (res) ->
        res.body.should.include { sampled: true, buildsInPeriod: 8, buildsRead: 3 }
        aggregates[0][0].$match.build.$in.length.should.equal 3
        get("/api/insights/flaky?#{period}")
      .then (res) ->
        res.body.should.include { sampled: true, buildsInPeriod: 8, buildsRead: 3 }

    it 'reads every build with exact=true', ->
      data.build = manyBuilds()
      get("/api/insights/speed?#{period}&exact=true").then (res) ->
        res.body.should.include { sampled: false, buildsInPeriod: 8, buildsRead: 8 }
        aggregates[0][0].$match.build.$in.length.should.equal 8
        get("/api/insights/flaky?#{period}&exact=true")
      .then (res) ->
        res.body.should.include { sampled: false, buildsRead: 8 }

    it 'keeps the community period limit with exact', ->
      setLicense(true)
      get('/api/insights/speed?since=2026-01-01&until=2026-03-15&exact=true').then (res) -> res.status.should.equal 403
