server = require('../../app')
auth = require('../api_objects/auth_api_object')
Preset = require('../../src/models/preset')
mongoose = require('mongoose')

chai = require('chai')
chaiHttp = require('chai-http')
should = chai.should()
chai.use chaiHttp

cookieOf = (res) ->
  res.headers['set-cookie'].pop().split(';')[0]

LANE = { product: 'Acme', type: 'e2e', stage: 'CI' }

describe 'Preset endpoints', ->

  adminCookie = null
  viewerCookie = null
  presetId = null
  uniqueName = "test-preset-#{Date.now()}"

  before (done) ->
    # Callback form on purpose: `Preset.init()` is a promise, and returning the
    # thenable from a `.then()` callback would chain onto the chai request and end
    # it a second time ("write after end").
    Preset.init (err) ->
      return done(err) if err
      auth.login server, { username: 'admin@test.com', password: 'password' }, 200, (res) ->
        adminCookie = cookieOf(res)
        auth.login server, { username: 'Viewer', password: 'password' }, 200, (vres) ->
          viewerCookie = cookieOf(vres)
          done()
      return
    return

  after (done) ->
    Preset.deleteMany({ name: uniqueName }).exec (err) -> done(err)
    return

  describe 'GET /api/preset', ->
    it 'requires a session', (done) ->
      chai.request(server).get('/api/preset').end (err, res) ->
        (res.status == 302 or res.status == 401).should.equal true
        done()
      return

    it 'lists presets for a logged-in user', (done) ->
      chai.request(server).get('/api/preset').set('Cookie', viewerCookie).end (err, res) ->
        res.should.have.status 200
        res.body.should.be.an 'array'
        done()
      return

  describe 'POST /api/preset', ->
    it 'refuses a non-admin with 403', (done) ->
      chai.request(server).post('/api/preset').set('Cookie', viewerCookie)
        .send({ name: uniqueName, lanes: [LANE] })
        .end (err, res) ->
          res.should.have.status 403
          res.body.message.should.equal 'Admin access required'
          done()
      return

    it 'needs at least one lane', (done) ->
      chai.request(server).post('/api/preset').set('Cookie', adminCookie)
        .send({ name: uniqueName })
        .end (err, res) ->
          res.should.have.status 400
          res.body.message.should.equal 'At least one lane is required'
          done()
      return

    it 'rejects lanes that do not share product and type', (done) ->
      chai.request(server).post('/api/preset').set('Cookie', adminCookie)
        .send({ name: uniqueName, lanes: [LANE, { product: 'Acme', type: 'api' }] })
        .end (err, res) ->
          res.should.have.status 400
          res.body.message.should.equal 'All lanes must share the same product and type'
          done()
      return

    it 'rejects lanes that differ only by product', (done) ->
      chai.request(server).post('/api/preset').set('Cookie', adminCookie)
        .send({ name: uniqueName, lanes: [LANE, { product: 'Orion', type: 'e2e' }] })
        .end (err, res) ->
          res.should.have.status 400
          res.body.message.should.equal 'All lanes must share the same product and type'
          done()
      return

    it 'creates a preset and persists it', (done) ->
      chai.request(server).post('/api/preset').set('Cookie', adminCookie)
        .send({ name: uniqueName, description: 'created by the api test', lanes: [LANE] })
        .end (err, res) ->
          res.should.have.status 201
          res.body._id.should.be.a 'string'
          res.body.name.should.equal uniqueName
          presetId = res.body._id
          Preset.findById(presetId).exec (err2, found) ->
            should.exist found
            found.name.should.equal uniqueName
            done()
      return

    it 'refuses a duplicate name', (done) ->
      chai.request(server).post('/api/preset').set('Cookie', adminCookie)
        .send({ name: uniqueName, lanes: [LANE] })
        .end (err, res) ->
          res.should.have.status 400
          res.body.message.should.equal 'A preset with that name already exists'
          done()
      return

  describe 'PUT /api/preset/:id', ->
    it 'refuses a non-admin with 403', (done) ->
      chai.request(server).put("/api/preset/#{presetId}").set('Cookie', viewerCookie)
        .send({ name: uniqueName, lanes: [LANE] })
        .end (err, res) ->
          res.should.have.status 403
          res.body.message.should.equal 'Admin access required'
          done()
      return

    it 'validates the lanes on update too', (done) ->
      chai.request(server).put("/api/preset/#{presetId}").set('Cookie', adminCookie)
        .send({ name: uniqueName, lanes: [{ product: 'Acme', type: 'e2e' }, { product: 'Acme', type: 'api' }] })
        .end (err, res) ->
          res.should.have.status 400
          res.body.message.should.equal 'All lanes must share the same product and type'
          done()
      return

    it 'returns 404 for an unknown preset', (done) ->
      unknownId = new mongoose.Types.ObjectId().toString()
      chai.request(server).put("/api/preset/#{unknownId}").set('Cookie', adminCookie)
        .send({ name: 'x', lanes: [LANE] })
        .end (err, res) ->
          res.should.have.status 404
          res.body.message.should.equal 'Preset not found'
          done()
      return

    it 'updates the description and lanes', (done) ->
      chai.request(server).put("/api/preset/#{presetId}").set('Cookie', adminCookie)
        .send({ description: 'updated', lanes: [LANE, { product: 'Acme', type: 'e2e', stage: 'prod' }] })
        .end (err, res) ->
          res.should.have.status 200
          res.body.description.should.equal 'updated'
          res.body.lanes.length.should.equal 2
          done()
      return

  describe 'DELETE /api/preset/:id', ->
    it 'refuses a non-admin with 403', (done) ->
      chai.request(server).delete("/api/preset/#{presetId}").set('Cookie', viewerCookie).end (err, res) ->
        res.should.have.status 403
        res.body.message.should.equal 'Admin access required'
        done()
      return

    it 'deletes the preset for an admin', (done) ->
      chai.request(server).delete("/api/preset/#{presetId}").set('Cookie', adminCookie).end (err, res) ->
        res.should.have.status 200
        res.body.message.should.equal 'Deleted'
        Preset.findById(presetId).exec (err2, found) ->
          should.not.exist found
          done()
      return
