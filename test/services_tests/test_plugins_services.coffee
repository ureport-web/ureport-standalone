server = require('../../app')
fs = require('fs')
path = require('path')
os = require('os')
auth = require('../api_objects/auth_api_object')

chai = require('chai')
chaiHttp = require('chai-http')
should = chai.should()
chai.use chaiHttp

cookieOf = (res) ->
  res.headers['set-cookie'].pop().split(';')[0]

describe 'Plugin endpoints', ->

  viewerCookies = null
  adminCookies = null

  before (done) ->
    auth.login server, { username: 'Viewer', password: 'password' }, 200, (res) ->
      viewerCookies = cookieOf(res)
      auth.login server, { username: 'admin@test.com', password: 'password' }, 200, (ares) ->
        adminCookies = cookieOf(ares)
        done()
    return

  describe 'GET /api/plugins', ->
    it 'requires a session', (done) ->
      chai.request(server).get('/api/plugins').end (err, res) ->
        (res.status == 302 or res.status == 401).should.equal true
        done()
      return

    it 'lists the loaded plugins with name and version for any logged-in user', (done) ->
      chai.request(server).get('/api/plugins').set('Cookie', viewerCookies).end (err, res) ->
        res.should.have.status 200
        res.body.plugins.should.be.an 'array'
        res.body.plugins.forEach (p) ->
          p.should.have.property 'name'
          p.should.have.property 'version'
        done()
      return

  describe 'GET /api/plugins/available', ->
    it 'needs a session', (done) ->
      chai.request(server).get('/api/plugins/available').end (err, res) ->
        (res.status == 302 or res.status == 401).should.equal true
        done()
      return

    it 'reports the missing feature server instead of crashing when it is not configured', (done) ->
      return done() if process.env.FEATURE_SERVER_URL
      chai.request(server).get('/api/plugins/available').set('Cookie', viewerCookies).end (err, res) ->
        res.should.have.status 503
        res.body.error.should.equal 'FEATURE_SERVER_URL not configured'
        done()
      return

  describe 'GET /api/plugins/agent/download and /zip', ->
    it 'needs a session', (done) ->
      chai.request(server).get('/api/plugins/agent/download').end (err, res) ->
        (res.status == 302 or res.status == 401).should.equal true
        done()
      return

    it 'serves the agent tarball to any logged-in user (no licence gate)', (done) ->
      chai.request(server).get('/api/plugins/agent/download').set('Cookie', viewerCookies).buffer().end (err, res) ->
        res.should.have.status 200
        res.headers['content-disposition'].should.contain 'ureport-agent.tar.gz'
        res.headers['content-length'].should.not.equal '0'
        done()
      return

    it 'serves the agent zip to any logged-in user', (done) ->
      chai.request(server).get('/api/plugins/agent/download/zip').set('Cookie', viewerCookies).buffer().end (err, res) ->
        res.should.have.status 200
        res.headers['content-disposition'].should.contain 'ureport-agent.zip'
        res.headers['content-length'].should.not.equal '0'
        done()
      return

  describe 'POST /api/plugins/:name/load', ->
    it 'refuses a non-admin with 403', (done) ->
      chai.request(server).post('/api/plugins/demo-plugin/load').set('Cookie', viewerCookies).end (err, res) ->
        res.should.have.status 403
        done()
      return

    it 'answers 400 for an unknown plugin when the caller is an admin', (done) ->
      chai.request(server).post('/api/plugins/demo-plugin/load').set('Cookie', adminCookies).end (err, res) ->
        res.should.have.status 400
        res.body.error.should.equal 'Failed to load plugin: demo-plugin'
        done()
      return

  describe 'POST /api/plugins/:name/upload (licence gate)', ->
    it 'refuses a non-admin with 403', (done) ->
      chai.request(server).post('/api/plugins/demo-plugin/upload').set('Cookie', viewerCookies).end (err, res) ->
        res.should.have.status 403
        done()
      return

    it 'rejects a request without a bundle as 400', (done) ->
      chai.request(server).post('/api/plugins/demo-plugin/upload').set('Cookie', adminCookies).end (err, res) ->
        res.should.have.status 400
        res.body.error.should.contain 'No file uploaded'
        done()
      return

    it 'refuses the bundle on a community licence with the feature gate message', (done) ->
      tmpFile = path.join(os.tmpdir(), "e2e-demo-plugin-#{Date.now()}.tar.gz")
      fs.writeFileSync(tmpFile, 'not-a-real-tarball')
      chai.request(server).post('/api/plugins/demo-plugin/upload')
        .set('Cookie', adminCookies)
        .attach('bundle', tmpFile)
        .end (err, res) ->
          fs.unlinkSync(tmpFile)
          res.should.have.status 403
          res.body.error.should.equal 'License does not include feature: demo-plugin'
          done()
      return
