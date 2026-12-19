server = require('../../app')
auth = require('../api_objects/auth_api_object')

chai = require('chai')
chaiHttp = require('chai-http')
should = chai.should()
chai.use chaiHttp

cookieOf = (res) ->
  res.headers['set-cookie'].pop().split(';')[0]

describe 'Database stats endpoints', ->

  adminCookie = null

  before (done) ->
    auth.login server, { username: 'admin@test.com', password: 'password' }, 200, (res) ->
      adminCookie = cookieOf(res)
      done()
    return

  describe 'GET /api/admin/db/stats', ->
    it 'requires a session', (done) ->
      chai.request(server).get('/api/admin/db/stats').end (err, res) ->
        (res.status == 302 or res.status == 401).should.equal true
        done()
      return

    it 'returns collections, total and usage for an admin', (done) ->
      chai.request(server).get('/api/admin/db/stats').set('Cookie', adminCookie).end (err, res) ->
        res.should.have.status 200
        res.body.collections.should.be.an 'array'
        res.body.collections.map((c) -> c.name).should.deep.equal ['builds', 'tests']
        res.body.total.should.have.property 'storageSize'
        res.body.total.sizeFormatted.should.be.a 'string'
        should.exist res.body.usage
        done()
      return

  describe 'POST /api/admin/db/estimate/before-date', ->
    it 'requires a session', (done) ->
      chai.request(server).post('/api/admin/db/estimate/before-date').send({ untilDate: '2030-01-01' }).end (err, res) ->
        (res.status == 302 or res.status == 401).should.equal true
        done()
      return

    it 'needs untilDate', (done) ->
      chai.request(server).post('/api/admin/db/estimate/before-date').set('Cookie', adminCookie)
        .send({})
        .end (err, res) ->
          res.should.have.status 400
          res.body.error.should.equal 'untilDate is required'
          done()
      return

    it 'rejects an invalid untilDate', (done) ->
      chai.request(server).post('/api/admin/db/estimate/before-date').set('Cookie', adminCookie)
        .send({ untilDate: 'not-a-date' })
        .end (err, res) ->
          res.should.have.status 400
          res.body.error.should.equal 'untilDate is not a valid date'
          done()
      return

    it 'rejects an invalid fromDate', (done) ->
      chai.request(server).post('/api/admin/db/estimate/before-date').set('Cookie', adminCookie)
        .send({ untilDate: '2030-01-01', fromDate: 'not-a-date' })
        .end (err, res) ->
          res.should.have.status 400
          res.body.error.should.equal 'fromDate is not a valid date'
          done()
      return

    it 'returns counts and an estimate for a valid date', (done) ->
      chai.request(server).post('/api/admin/db/estimate/before-date').set('Cookie', adminCookie)
        .send({ untilDate: '2030-01-01' })
        .end (err, res) ->
          res.should.have.status 200
          res.body.buildCount.should.be.a 'number'
          res.body.testCount.should.be.a 'number'
          res.body.estimatedBytes.should.be.a 'number'
          res.body.sizeFormatted.should.be.a 'string'
          done()
      return

  describe 'POST /api/admin/db/estimate/strip-steps', ->
    it 'needs untilDate', (done) ->
      chai.request(server).post('/api/admin/db/estimate/strip-steps').set('Cookie', adminCookie)
        .send({})
        .end (err, res) ->
          res.should.have.status 400
          res.body.error.should.equal 'untilDate is required'
          done()
      return

    it 'rejects an invalid untilDate', (done) ->
      chai.request(server).post('/api/admin/db/estimate/strip-steps').set('Cookie', adminCookie)
        .send({ untilDate: 'not-a-date' })
        .end (err, res) ->
          res.should.have.status 400
          res.body.error.should.equal 'untilDate is not a valid date'
          done()
      return

    it 'reports zero when no builds are older than the date', (done) ->
      chai.request(server).post('/api/admin/db/estimate/strip-steps').set('Cookie', adminCookie)
        .send({ untilDate: '2000-01-01' })
        .end (err, res) ->
          res.should.have.status 200
          res.body.testCount.should.equal 0
          res.body.estimatedBytes.should.equal 0
          should.exist res.body.note
          done()
      return

  describe 'POST /api/admin/db/estimate/by-lane', ->
    it 'needs product and type', (done) ->
      chai.request(server).post('/api/admin/db/estimate/by-lane').set('Cookie', adminCookie)
        .send({ product: 'Acme' })
        .end (err, res) ->
          res.should.have.status 400
          res.body.error.should.equal 'product and type are required'
          done()
      return

    it 'returns zeros for a lane with no builds', (done) ->
      chai.request(server).post('/api/admin/db/estimate/by-lane').set('Cookie', adminCookie)
        .send({ product: 'NoSuchProduct', type: 'none' })
        .end (err, res) ->
          res.should.have.status 200
          res.body.buildCount.should.equal 0
          res.body.testCount.should.equal 0
          res.body.estimatedBytes.should.equal 0
          done()
      return

    it 'counts the seeded lane', (done) ->
      chai.request(server).post('/api/admin/db/estimate/by-lane').set('Cookie', adminCookie)
        .send({ product: 'uReport', type: 'API' })
        .end (err, res) ->
          res.should.have.status 200
          res.body.buildCount.should.be.above 0
          res.body.testCount.should.be.a 'number'
          res.body.sizeFormatted.should.be.a 'string'
          done()
      return
