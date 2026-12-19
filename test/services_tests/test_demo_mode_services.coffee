chai = require('chai')
chaiHttp = require('chai-http')
should = chai.should()
chai.use chaiHttp

User = require('../../src/models/user')

cookieOf = (res) ->
  res.headers['set-cookie'].pop().split(';')[0]

demo = { username: 'demo', password: 'password' }

# The demo instance is the same app with UREPORT_IS_DEMO=true. app.js installs the
# write-blocking middleware at require time, so these tests load a second app
# instance with the flag set; the rest of the suite keeps the normal one.
describe 'Demo instance (UREPORT_IS_DEMO=true)', ->

  demoServer = null
  demoCookie = null

  before (done) ->
    process.env.UREPORT_IS_DEMO = 'true'
    delete require.cache[require.resolve('../../app')]
    demoServer = require('../../app')
    User.deleteMany({ username: 'demo' }).exec (err) ->
      return done(err) if err
      user = new User({
        username: 'demo'
        displayname: 'Demo'
        email: 'demo@test.com'
        password: 'password'
        role: 'admin'
        status: 'active'
      })
      user.save (err2) ->
        return done(err2) if err2
        chai.request(demoServer).post('/api/login').send(demo).end (err3, res) ->
          res.should.have.status 200
          demoCookie = cookieOf(res)
          done()
    return

  after (done) ->
    delete process.env.UREPORT_IS_DEMO
    delete require.cache[require.resolve('../../app')]
    User.deleteMany({ username: 'demo' }).exec (err) -> done(err)
    return

  describe 'login', ->
    it 'accepts the demo user on a demo instance', (done) ->
      chai.request(demoServer).post('/api/login').send(demo).end (err, res) ->
        res.should.have.status 200
        done()
      return

    it 'keeps concurrent demo sessions alive (no SESSION_TERMINATED)', (done) ->
      chai.request(demoServer).post('/api/login').send(demo).end (err, first) ->
        firstCookie = cookieOf(first)
        chai.request(demoServer).post('/api/login').send(demo).end (err2, second) ->
          secondCookie = cookieOf(second)
          chai.request(demoServer).get('/api/setting/find/all').set('Cookie', firstCookie).end (err3, a) ->
            a.should.have.status 200
            chai.request(demoServer).get('/api/setting/find/all').set('Cookie', secondCookie).end (err4, b) ->
              b.should.have.status 200
              done()
      return

  describe 'write blocking', ->
    it 'blocks a POST that is not on the read-only whitelist', (done) ->
      chai.request(demoServer).post('/api/build/status/calculate').set('Cookie', demoCookie).send({}).end (err, res) ->
        res.should.have.status 403
        res.body.message.should.equal 'Demo mode: write operations are disabled.'
        done()
      return

    it 'blocks PUT', (done) ->
      chai.request(demoServer).put('/api/setting/does-not-matter').set('Cookie', demoCookie).send({}).end (err, res) ->
        res.should.have.status 403
        res.body.message.should.equal 'Demo mode: write operations are disabled.'
        done()
      return

    it 'blocks DELETE', (done) ->
      chai.request(demoServer).delete('/api/user/does-not-matter').set('Cookie', demoCookie).end (err, res) ->
        res.should.have.status 403
        res.body.message.should.equal 'Demo mode: write operations are disabled.'
        done()
      return

    it 'still allows a read-only POST on the whitelist', (done) ->
      chai.request(demoServer).post('/api/test/filter').set('Cookie', demoCookie).send({}).end (err, res) ->
        res.status.should.not.equal 403
        done()
      return

    it 'allows POST /api/logout', (done) ->
      chai.request(demoServer).post('/api/login').send(demo).end (err, login) ->
        cookie = cookieOf(login)
        chai.request(demoServer).post('/api/logout').set('Cookie', cookie).end (err2, res) ->
          res.should.have.status 200
          done()
      return
