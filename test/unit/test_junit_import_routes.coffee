chai   = require('chai')
chai.use(require('chai-http'))
should = chai.should()
express = require('express')

# Route tests without a database, same approach as test_purge_routes: the models, the build service
# and the audit helper are replaced in the require cache while the build router loads. The JUnit
# parser and multer are real.
process.env.NODE_ENV = 'test'
stubbed = []
stub = (modulePath, exports) ->
  resolved = require.resolve(modulePath)
  stubbed.push { resolved: resolved, previous: require.cache[resolved] }
  require.cache[resolved] = { id: resolved, filename: resolved, loaded: true, exports: exports }
restoreStubs = ->
  for s in stubbed
    if s.previous then require.cache[s.resolved] = s.previous else delete require.cache[s.resolved]

lanes = []         # the lane object findOrCreateBuild was called with
inserted = []      # every insertMany batch
closed = []        # closeBuild calls
audits = []
closeResult = { code: 'OK', status: { total: 3, pass: 2, fail: 1, skip: 0 } }

stub('../../src/utils/build_service', {
  findOrCreateBuild: (lane, cb) -> lanes.push(lane); cb(null, Object.assign({ _id: 'b1' }, lane))
  closeBuild: (id, options, cb) -> closed.push({ id: id, options: options }); cb(null, closeResult)
})
stub('../../src/models/build', {})
stub('../../src/models/test', { insertMany: (docs, opts, cb) -> inserted.push(docs); cb(null, docs) })
stub('../../src/models/purge_job', {})
stub('../../src/models/audit', class FakeAudit then save: (cb) -> cb?())
stub('../../src/models/setting', {})
stub('../../src/models/test_relation', {})
stub('../../src/models/user', {})
stub('../../src/models/quarantined_test', {})
stub('../../src/utils/register_audit', (req, res, type, action, entity, overrides) -> audits.push({ type: type, action: action, overrides: overrides }))

resolved = require.resolve('../../src/routes/build')
delete require.cache[resolved]
buildRouter = require('../../src/routes/build')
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

xml = (cases) -> "<testsuite name=\"s\" timestamp=\"2024-01-01T10:00:00\">#{cases}</testsuite>"
three = xml('<testcase classname="c" name="a"/><testcase classname="c" name="b"/><testcase classname="c" name="x"><failure message="m">s</failure></testcase>')
many = (n) -> xml(('<testcase classname="c" name="t' + i + '"/>' for i in [0...n]).join(''))

itc = (name, fn) -> it name, (done) -> fn(done); undefined

# a request with the build fields and one file
upload = (role, fields = {}, files = [three]) ->
  req = chai.request(makeApp(role)).post('/api/build/import/junit')
  for k, v of Object.assign({ product: 'P', type: 'T', build: '7' }, fields)
    req = req.field(k, v) if v isnt undefined
  files.forEach (f, i) -> req = req.attach('file', Buffer.from(f), "r#{i}.xml")
  req

describe 'POST /api/build/import/junit', ->

  beforeEach ->
    lanes.length = 0
    inserted.length = 0
    closed.length = 0
    audits.length = 0
    closeResult = { code: 'OK', status: { total: 3, pass: 2, fail: 1, skip: 0 } }

  itc 'imports a file: saves the tests on the build, closes it and returns the counts', (done) ->
    upload('admin', { stage: 'nightly', team: 'blue' }).end (err, res) ->
      res.status.should.equal 200
      res.body.build.should.include { _id: 'b1', product: 'P', type: 'T', stage: 'nightly', team: 'blue' }
      res.body.files.should.equal 1
      res.body.tests.should.deep.equal { saved: 3, skipped_invalid: 0 }
      res.body.status.should.deep.equal { total: 3, pass: 2, fail: 1, skip: 0 }
      lanes[0].should.include { product: 'P', type: 'T', build: '7', stage: 'nightly', team: 'blue' }
      inserted[0].every((t) -> t.build is 'b1').should.equal true
      closed.should.deep.equal [{ id: 'b1', options: {} }]
      audits[0].type.should.equal 'BUILD_IMPORT'
      done()

  itc 'never returns a list of failed uids', (done) ->
    upload('admin').end (err, res) ->
      JSON.stringify(res.body).should.not.contain 'c.x'
      res.body.should.not.have.property 'failedUids'
      done()

  itc 'saves in batches of 100', (done) ->
    upload('admin', {}, [many(250)]).end (err, res) ->
      res.status.should.equal 200
      inserted.map((b) -> b.length).should.deep.equal [100, 100, 50]
      res.body.tests.saved.should.equal 250
      done()

  itc 'does not close the build when close is false, and returns no status', (done) ->
    upload('admin', { close: 'false' }).end (err, res) ->
      res.status.should.equal 200
      closed.length.should.equal 0
      res.body.should.not.have.property 'status'
      done()

  itc 'takes several files into one build', (done) ->
    upload('admin', {}, [three, xml('<testcase classname="d" name="z"/>')]).end (err, res) ->
      res.body.files.should.equal 2
      lanes.length.should.equal 1
      res.body.tests.saved.should.equal 4
      done()

  itc 'passes extras as an object and uses a custom uid template', (done) ->
    upload('admin', { extras: '{"a":"1"}', uid_template: '{name}' }).end (err, res) ->
      res.status.should.equal 200
      lanes[0].extras.should.deep.equal { a: '1' }
      inserted[0].map((t) -> t.uid).should.deep.equal ['a', 'b', 'x']
      done()

  itc 'reports shared uids', (done) ->
    upload('admin', {}, [three, three]).end (err, res) ->
      res.body.duplicate_uids.length.should.equal 3
      res.body.duplicate_uids[0].count.should.equal 2
      done()

  describe 'refusals, with nothing saved', ->
    nothingSaved = ->
      lanes.length.should.equal 0
      inserted.length.should.equal 0
      closed.length.should.equal 0

    itc 'answers 403 to a viewer', (done) ->
      upload('viewer').end (err, res) ->
        res.status.should.equal 403
        nothingSaved()
        done()

    itc 'answers 400 when product, type or build is missing, with the same messages as POST /api/build', (done) ->
      upload('admin', { product: undefined }).end (err, res) ->
        res.status.should.equal 400
        res.body.error.should.equal 'Product is mandatory'
        upload('admin', { type: undefined }).end (err2, res2) ->
          res2.body.error.should.equal 'Type is mandatory'
          upload('admin', { build: undefined }).end (err3, res3) ->
            res3.body.error.should.equal 'Build is mandatory'
            nothingSaved()
            done()

    itc 'answers 400 when there is no file', (done) ->
      upload('admin', {}, []).end (err, res) ->
        res.status.should.equal 400
        nothingSaved()
        done()

    itc 'answers 400 naming the file number when XML is invalid', (done) ->
      upload('admin', {}, [three, '<a><b></a>']).end (err, res) ->
        res.status.should.equal 400
        res.body.error.should.match /^file 2 is not valid JUnit XML/
        nothingSaved()
        done()

    itc 'answers 400 to a DOCTYPE', (done) ->
      upload('admin', {}, ['<?xml version="1.0"?><!DOCTYPE a [<!ENTITY e "x">]><testsuite name="s"><testcase name="&e;"/></testsuite>']).end (err, res) ->
        res.status.should.equal 400
        res.body.error.should.match /DOCTYPE/
        nothingSaved()
        done()

    itc 'answers 400 to bad extras and to a bad uid_template', (done) ->
      upload('admin', { extras: '[1]' }).end (err, res) ->
        res.status.should.equal 400
        upload('admin', { extras: 'nope' }).end (err2, res2) ->
          res2.status.should.equal 400
          upload('admin', { uid_template: '{x}' }).end (err3, res3) ->
            res3.status.should.equal 400
            nothingSaved()
            done()

    itc 'answers 400 when the files hold no test case', (done) ->
      upload('admin', {}, ['<testsuite name="s"></testsuite>']).end (err, res) ->
        res.status.should.equal 400
        nothingSaved()
        done()

    itc 'answers 413 to a file over 20 MB', (done) ->
      big = 'a'.repeat(21 * 1024 * 1024)
      upload('admin', {}, [big]).end (err, res) ->
        res.status.should.equal 413
        res.body.error.should.match /larger than the import limit/
        nothingSaved()
        done()
