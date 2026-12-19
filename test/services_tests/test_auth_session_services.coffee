server = require('../../app')
auth = require('../api_objects/auth_api_object')

chai = require('chai')
chaiHttp = require('chai-http')
should = chai.should()
chai.use chaiHttp

cookieOf = (res) ->
  res.headers['set-cookie'].pop().split(';')[0]

describe 'Authentication session lifecycle', ->

  describe 'GET /api/me', ->
    it 'returns 401 without a session', (done) ->
      chai.request(server).get('/api/me').end (err, res) ->
        res.should.have.status 401
        res.body.message.should.equal 'Not authenticated'
        done()
      return

    it 'returns the session for a logged-in user', (done) ->
      auth.login server, { username: 'Viewer', password: 'password' }, 200, (res) ->
        cookie = cookieOf(res)
        chai.request(server).get('/api/me').set('Cookie', cookie).end (err, me) ->
          me.should.have.status 200
          me.body.should.have.property 'session'
          done()
      return

  describe 'POST /api/login with bad credentials', ->
    it 'refuses a wrong password with 401 and a generic message', (done) ->
      chai.request(server).post('/api/login')
        .send({ username: 'Viewer', password: 'not-the-password' })
        .end (err, res) ->
          res.should.have.status 401
          res.body.message.should.equal 'Invalid username or password'
          done()
      return

    it 'refuses an unknown user with the same message (no user enumeration)', (done) ->
      chai.request(server).post('/api/login')
        .send({ username: 'no-such-user@test.com', password: 'password' })
        .end (err, res) ->
          res.should.have.status 401
          res.body.message.should.equal 'Invalid username or password'
          done()
      return

  describe 'POST /api/logout', ->
    it 'destroys the session, so /api/me is 401 afterwards', (done) ->
      auth.login server, { username: 'Viewer', password: 'password' }, 200, (res) ->
        cookie = cookieOf(res)
        chai.request(server).post('/api/logout').set('Cookie', cookie).end (err, out) ->
          out.should.have.status 200
          chai.request(server).get('/api/me').set('Cookie', cookie).end (err2, me) ->
            me.should.have.status 401
            done()
      return

  describe 'a second login as the same user', ->
    it 'ends the first session (401 SESSION_TERMINATED) and leaves the second working', (done) ->
      admin = { username: 'admin@test.com', password: 'password' }
      auth.login server, admin, 200, (res1) ->
        first = cookieOf(res1)
        auth.login server, admin, 200, (res2) ->
          second = cookieOf(res2)
          chai.request(server).post('/api/audit/admin/filter').set('Cookie', first).send({}).end (err, kicked) ->
            kicked.should.have.status 401
            kicked.body.code.should.equal 'SESSION_TERMINATED'
            chai.request(server).post('/api/audit/admin/filter').set('Cookie', second).send({}).end (err2, alive) ->
              alive.should.have.status 200
              done()
      return
