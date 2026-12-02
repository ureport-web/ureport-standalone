chai   = require('chai')
should = chai.should()
{ resolveAssignee } = require('../../src/utils/assignee_resolver')

# A stand-in for the User model: answers findOne({ username }).select().exec and records what it was asked.
fakeUsers = (rows, opts = {}) ->
  asked = []
  model =
    asked: asked
    findOne: (query) ->
      asked.push query
      chain =
        select: -> chain
        exec: (cb) ->
          return cb(new Error('db down')) if opts.fails
          cb(null, rows.filter((r) -> r.username is query.username)[0] or null)
      chain
  model

describe 'resolveAssignee', ->

  it 'looks the user id up when only a username is sent', (done) ->
    users = fakeUsers([{ _id: 'u-sam', username: 'sam' }])
    item = { username: 'sam', uid: 'checkout > pay with saved card' }
    resolveAssignee item, (err) ->
      should.not.exist err
      item.user.should.equal 'u-sam'
      users.asked.should.deep.equal [{ username: 'sam' }]
      done()
    , users

  it 'keeps the user id the caller sent and does not query', (done) ->
    users = fakeUsers([{ _id: 'u-sam', username: 'sam' }])
    item = { username: 'sam', user: 'u-other' }
    resolveAssignee item, (err) ->
      should.not.exist err
      item.user.should.equal 'u-other'
      users.asked.length.should.equal 0
      done()
    , users

  it 'does nothing when neither a user nor a username is sent', (done) ->
    users = fakeUsers([])
    resolveAssignee {}, (err) ->
      should.not.exist err
      users.asked.length.should.equal 0
      done()
    , users

  it 'reports an unknown username and leaves the item without a user', (done) ->
    users = fakeUsers([{ _id: 'u-sam', username: 'sam' }])
    item = { username: 'nobody' }
    resolveAssignee item, (err) ->
      err.should.equal 'User not found: nobody'
      item.should.not.have.property 'user'
      done()
    , users

  it 'reports a failed lookup', (done) ->
    users = fakeUsers([], { fails: true })
    resolveAssignee { username: 'sam' }, (err) ->
      err.should.equal 'db down'
      done()
    , users
