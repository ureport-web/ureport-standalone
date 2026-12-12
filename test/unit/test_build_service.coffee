chai = require('chai')
chai.should()
{ createBuildService } = require('../../src/utils/build_service')

# Fakes for the collaborators: a Build model, a Test model, cache, evaluator and hooks.
makeDeps = (opts = {}) ->
  calls = { cacheDel: [], evaluated: [], emitted: [], order: [], saved: [], query: null }
  uidCols = opts.uidCols or []
  existing = opts.existing or null

  FakeBuild = (init) ->
    @init = init
    @status = null
    @save = (cb) ->
      calls.saved.push this
      cb(null, this)
    this
  FakeBuild.findOne = (q) ->
    calls.query = q
    { exec: (cb) -> cb(null, if q._id then opts.byId else existing) }
  FakeBuild.initBuild = (body) ->
    b = new FakeBuild(body)
    b.product = body.product
    b.type = body.type
    b
  FakeBuild.updateAttributes = (b, body) -> b.updated = body
  FakeBuild.updateStatus = (b, status) -> b.statusSet = status

  Test =
    aggregate: (pipeline) ->
      calls.pipeline = pipeline
      { exec: (cb) -> cb(null, uidCols) }

  deps =
    Build: FakeBuild
    Test: Test
    cache: { del: (k) -> calls.cacheDel.push k }
    evaluator: { evaluateQuarantineRules: (b) -> calls.order.push 'evaluate'; calls.evaluated.push b }
    hooks: { emit: (name, payload) -> calls.order.push 'hook'; calls.emitted.push [name, payload] }
    ObjectId: (id) -> id
  { deps, calls }

describe 'build service', ->

  describe 'buildLaneQuery', ->
    it 'matches absent lane fields as null and absent extras as empty or null', ->
      { deps } = makeDeps()
      q = createBuildService(deps).buildLaneQuery({ product: 'p', type: 't', build: 5 })
      q.$and.should.deep.include { build: 5 }
      q.$and.should.deep.include { is_archive: false }
      q.$and.should.deep.include { $or: [{ product: 'p' }] }
      q.$and.should.deep.include { $or: [{ stage: null }] }
      q.$and.should.deep.include { $or: [{ platform_version: null }] }
      q.$and.should.deep.include { extras_key: { $in: ['', null] } }

    it 'uses sent lane fields, the archive flag and the extras key', ->
      { deps } = makeDeps()
      q = createBuildService(deps).buildLaneQuery({ product: 'p', type: 't', build: 5, stage: 'nightly', team: 'a', is_archive: true, extras: { b: '2', a: '1' } })
      q.$and.should.deep.include { $or: [{ stage: 'nightly' }] }
      q.$and.should.deep.include { $or: [{ team: 'a' }] }
      q.$and.should.deep.include { is_archive: true }
      q.$and.should.deep.include { extras_key: 'a=1|b=2' }

    it 'covers every lane field, so two lanes never share a build', ->
      { deps } = makeDeps()
      q = createBuildService(deps).buildLaneQuery({ product: 'p', type: 't', build: 5 })
      fields = []
      q.$and.forEach (c) -> fields.push(Object.keys(c.$or[0])[0]) if c.$or
      fields.sort().should.eql ['browser', 'device', 'platform', 'platform_version', 'product', 'stage', 'team', 'type', 'version']

  describe 'findOrCreateBuild', ->
    it 'creates a build when the lane has none, and clears the lane cache', (done) ->
      { deps, calls } = makeDeps()
      createBuildService(deps).findOrCreateBuild { product: 'p', type: 't', build: 5, status: { pass: 1 } }, (err, b) ->
        return done(err) if err
        b.product.should.equal 'p'
        b.statusSet.should.eql { pass: 1 }
        calls.cacheDel.should.eql ['entity:others:p:t']
        done()

    it 'updates the existing build and clears its test cache too', (done) ->
      existing = { _id: 'abc', product: 'p', type: 't', save: (cb) -> cb(null, this) }
      { deps, calls } = makeDeps({ existing })
      createBuildService(deps).findOrCreateBuild { product: 'p', type: 't', build: 5 }, (err, b) ->
        return done(err) if err
        b.should.equal existing
        existing.updated.build.should.equal 5
        calls.cacheDel.should.eql ['test:v2:abc', 'entity:others:p:t']
        done()

  describe 'closeBuild', ->
    it 'reports NO_TESTS when the build has no tests', (done) ->
      { deps } = makeDeps()
      createBuildService(deps).closeBuild 'b1', {}, (err, r) ->
        r.code.should.equal 'NO_TESTS'
        done(err)

    it 'counts the last status per uid and strips the rerun prefix', (done) ->
      uidCols = [{ _id: 'a', status: 'PASS' }, { _id: 'b', status: 'RERUN_PASS' }, { _id: 'c', status: 'FAIL' }, { _id: 'd', status: 'SKIP' }]
      { deps } = makeDeps({ uidCols, byId: { _id: 'b1', save: (cb) -> cb(null, this) } })
      createBuildService(deps).closeBuild 'b1', { update: false }, (err, r) ->
        r.code.should.equal 'OK'
        r.status.should.eql { total: 4, pass: 2, fail: 1, skip: 1 }
        done(err)

    it 'does not collect failed uids unless asked, so a huge failure builds no list', (done) ->
      uidCols = [{ _id: 'a', status: 'PASS' }, { _id: 'c', status: 'FAIL' }, { _id: 'd', status: 'SKIP' }]
      { deps } = makeDeps({ uidCols })
      svc = createBuildService(deps)
      svc.closeBuild 'b1', { update: false }, (err, r) ->
        (r.failedUids is undefined).should.equal true
        svc.closeBuild 'b1', { update: false, withFailedUids: true }, (err2, r2) ->
          r2.failedUids.should.eql ['c', 'd']
          done(err2)

    it 'sorts by start_time then _id and takes the last status per uid', (done) ->
      { deps, calls } = makeDeps({ uidCols: [{ _id: 'a', status: 'PASS' }] })
      createBuildService(deps).closeBuild 'b1', { update: false }, (err) ->
        calls.pipeline[1].should.eql { $sort: { start_time: 1, _id: 1 } }
        calls.pipeline[2].should.eql { $group: { _id: '$uid', status: { $last: '$status' } } }
        done(err)

    it 'is a dry run when update is false: nothing saved, no evaluation, no hook', (done) ->
      build = { _id: 'b1', save: (cb) -> throw new Error('must not save') }
      { deps, calls } = makeDeps({ uidCols: [{ _id: 'a', status: 'PASS' }], byId: build })
      createBuildService(deps).closeBuild 'b1', { update: false }, (err, r) ->
        r.code.should.equal 'OK'
        calls.evaluated.length.should.equal 0
        calls.emitted.length.should.equal 0
        done(err)

    it 'treats a value that is not exactly true as a dry run', (done) ->
      build = { _id: 'b1', save: (cb) -> throw new Error('must not save') }
      { deps, calls } = makeDeps({ uidCols: [{ _id: 'a', status: 'PASS' }], byId: build })
      createBuildService(deps).closeBuild 'b1', { update: 'false' }, (err, r) ->
        r.code.should.equal 'OK'
        calls.evaluated.length.should.equal 0
        done(err)

    it 'saves the status and end_time on a real close, then evaluates quarantine and emits the hook after the callback', (done) ->
      saved = false
      build = { _id: 'b1', end_time: 100, save: (cb) -> saved = true; cb(null, this) }
      { deps, calls } = makeDeps({ uidCols: [{ _id: 'a', status: 'FAIL' }], byId: build })
      createBuildService(deps).closeBuild 'b1', {}, (err, r) ->
        calls.order.push 'callback'
        saved.should.equal true
        r.status.should.eql { total: 1, pass: 0, fail: 1, skip: 0 }
        build.prev_end_time.should.equal 100
        calls.cacheDel.should.eql ['test:v2:b1']
        setTimeout(->
          calls.order.should.eql ['callback', 'evaluate', 'hook']
          calls.emitted[0][0].should.equal 'onBuildComplete'
          calls.emitted[0][1].statusSummary.should.eql r.status
          done()
        , 0)

    it 'reports NO_BUILD when a real close finds tests but no build', (done) ->
      { deps } = makeDeps({ uidCols: [{ _id: 'a', status: 'PASS' }], byId: null })
      createBuildService(deps).closeBuild 'b1', {}, (err, r) ->
        r.code.should.equal 'NO_BUILD'
        done(err)
