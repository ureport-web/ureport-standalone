server = require('../../app')
auth = require('../api_objects/auth_api_object')
User = require('../../src/models/user')
UserFav = require('../../src/models/userFavorite')

chai = require('chai')
chaiHttp = require('chai-http')
should = chai.should()
chai.use chaiHttp

cookieOf = (res) ->
  res.headers['set-cookie'].pop().split(';')[0]

describe 'User favorite endpoints', ->

  viewerCookie = null
  adminCookie = null
  viewerId = null
  adminId = null

  before (done) ->
    auth.login server, { username: 'Viewer', password: 'password' }, 200, (res) ->
      viewerCookie = cookieOf(res)
      auth.login server, { username: 'admin@test.com', password: 'password' }, 200, (ares) ->
        adminCookie = cookieOf(ares)
        User.findOne({ username: 'Viewer' }).exec (err, viewer) ->
          return done(err) if err
          viewerId = viewer._id.toString()
          User.findOne({ username: 'admin@test.com' }).exec (err2, admin) ->
            return done(err2) if err2
            adminId = admin._id.toString()
            UserFav.deleteMany({ userid: { $in: [viewer._id, admin._id] } }).exec (err3) -> done(err3)
    return

  after (done) ->
    UserFav.deleteMany({ userid: { $in: [viewerId, adminId] } }).exec (err) -> done(err)
    return

  describe 'GET /api/user/favorite/:id', ->
    it 'returns the caller own record (null when there is none yet)', (done) ->
      chai.request(server).get("/api/user/favorite/#{viewerId}").set('Cookie', viewerCookie).end (err, res) ->
        res.should.have.status 200
        should.not.exist res.body
        done()
      return

    it 'refuses another user id with 403', (done) ->
      chai.request(server).get("/api/user/favorite/#{adminId}").set('Cookie', viewerCookie).end (err, res) ->
        res.should.have.status 403
        res.body.error.should.equal "You don't have permission"
        done()
      return

  describe 'POST /api/user/favorite', ->
    it 'refuses another user id with 403', (done) ->
      chai.request(server).post('/api/user/favorite').set('Cookie', viewerCookie)
        .send({ userid: adminId, username: 'admin@test.com', pinned: [] })
        .end (err, res) ->
          res.should.have.status 403
          UserFav.countDocuments({ userid: adminId }).exec (err2, n) ->
            n.should.equal 0
            done()
      return

    it 'creates the record for the caller', (done) ->
      chai.request(server).post('/api/user/favorite').set('Cookie', viewerCookie)
        .send({
          userid: viewerId
          username: 'Viewer'
          pinned: [{ product: 'Acme', type: 'e2e', uid: 'uid-1' }]
        })
        .end (err, res) ->
          res.should.have.status 200
          res.body.pinned.length.should.equal 1
          res.body.pinned[0].uid.should.equal 'uid-1'
          done()
      return

    it 'updates the existing record instead of creating a second one', (done) ->
      chai.request(server).post('/api/user/favorite').set('Cookie', viewerCookie)
        .send({
          userid: viewerId
          username: 'Viewer'
          pinned: [{ product: 'Acme', type: 'e2e', uid: 'uid-2' }]
        })
        .end (err, res) ->
          res.should.have.status 200
          UserFav.countDocuments({ userid: viewerId }).exec (err2, n) ->
            n.should.equal 1
            UserFav.findOne({ userid: viewerId }).exec (err3, doc) ->
              doc.pinned.length.should.equal 1
              doc.pinned[0].uid.should.equal 'uid-2'
              done()
      return

  describe 'PUT /api/user/favorite/:id', ->
    it 'refuses another user id with 403', (done) ->
      chai.request(server).put("/api/user/favorite/#{adminId}").set('Cookie', viewerCookie)
        .send({ pinned: [] })
        .end (err, res) ->
          res.should.have.status 403
          done()
      return

    it 'updates the caller own pinned list', (done) ->
      chai.request(server).put("/api/user/favorite/#{viewerId}").set('Cookie', viewerCookie)
        .send({ pinned: [{ product: 'Acme', type: 'e2e', uid: 'uid-3' }, { product: 'Orion', type: 'integration', uid: 'uid-4' }] })
        .end (err, res) ->
          res.should.have.status 200
          res.body.pinned.length.should.equal 2
          chai.request(server).get("/api/user/favorite/#{viewerId}").set('Cookie', viewerCookie).end (err2, got) ->
            got.should.have.status 200
            got.body.pinned.length.should.equal 2
            got.body.pinned[0].uid.should.equal 'uid-3'
            done()
      return

  describe 'when the account is deleted', ->
    it 'removes the user favorite record with the user', (done) ->
      stamp = Date.now().toString(36)
      user = new User({
        username: "favdel#{stamp}"
        displayname: 'Favorite Cleanup'
        email: "favdel#{stamp}@test.com"
        password: 'password'
        role: 'viewer'
        status: 'active'
      })
      user.save (err, saved) ->
        return done(err) if err
        fav = new UserFav({ userid: saved._id, username: saved.username, pinned: [{ product: 'Acme', type: 'e2e', uid: 'cleanup-uid' }] })
        fav.save (err2) ->
          return done(err2) if err2
          chai.request(server).delete("/api/user/#{saved._id}").set('Cookie', adminCookie).end (err3, res) ->
            res.should.have.status 200
            User.findOne({_id: saved._id}).exec (err4, gone) ->
              return done(err4) if err4
              should.not.exist gone
              UserFav.countDocuments({ userid: saved._id }).exec (err5, n) ->
                return done(err5) if err5
                n.should.equal 0
                done()
      return

    it 'no longer exposes DELETE on the favorite route', (done) ->
      chai.request(server).delete("/api/user/favorite/#{viewerId}").set('Cookie', viewerCookie).end (err, res) ->
        res.should.have.status 404
        done()
      return
