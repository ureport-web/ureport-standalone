chai   = require('chai')
should = chai.should()
{ sameFailure, resolveAssignmentsForTriage } = require('../../src/utils/assignment_resolver')

# A stand-in for the Assignment model: holds rows, answers find({ state, $or }) and records updateMany.
fakeAssignment = (rows, opts = {}) ->
  updates = []
  model =
    updates: updates
    find: (query) ->
      exec: (cb) ->
        return cb(new Error('db down')) if opts.findFails
        hits = rows.filter (r) ->
          r.state is query.state and query.$or.some (c) -> c.product is r.product and c.type is r.type and c.uid is r.uid
        cb(null, hits)
    updateMany: (filter, set) ->
      exec: (cb) ->
        return cb(new Error('write failed')) if opts.updateFails
        updates.push { filter, set }
        cb(null, { nModified: filter._id.$in.length })
  model

row = (id, uid, failure, more = {}) -> Object.assign({ _id: id, product: 'p', type: 't', uid: uid, state: 'OPEN', failure: failure }, more)
triage = (uid, failure) -> { uid: uid, product: 'p', type: 't', failure: failure }

describe 'assignment_resolver.sameFailure', ->

  it 'same token is the same failure, whatever the message says', ->
    sameFailure({ token: 'a', error_message: 'x' }, { token: 'a', error_message: 'y' }).should.equal true

  it 'different tokens are different failures even with the same message', ->
    sameFailure({ token: 'a', error_message: 'x' }, { token: 'b', error_message: 'x' }).should.equal false

  it 'without a token on both sides it falls back to the error message', ->
    sameFailure({ error_message: 'boom' }, { token: 'a', error_message: 'boom' }).should.equal true
    sameFailure({ error_message: 'boom' }, { error_message: 'bang' }).should.equal false

  it 'missing or empty values never match', ->
    sameFailure({}, {}).should.equal false
    sameFailure({ token: '', error_message: '' }, { token: '', error_message: '' }).should.equal false
    sameFailure(null, { token: 'a' }).should.equal false
    sameFailure({ token: 'a' }, undefined).should.equal false

describe 'assignment_resolver.resolveAssignmentsForTriage', ->

  it 'closes the open assignment for the same test and failure', (done) ->
    model = fakeAssignment([row('a1', 'u1', { token: 't1' })])
    resolveAssignmentsForTriage model, triage('u1', { token: 't1' }), (err, n) ->
      should.not.exist err
      n.should.equal 1
      model.updates[0].filter._id.$in.should.deep.equal ['a1']
      model.updates[0].set.state.should.equal 'RESOLVED'
      model.updates[0].set.resolved_reason.should.equal 'triage'
      model.updates[0].set.resolved_at.should.be.instanceOf Date
      done()

  it 'leaves an assignment for a different failure of the same test open', (done) ->
    model = fakeAssignment([row('a1', 'u1', { token: 't1' })])
    resolveAssignmentsForTriage model, triage('u1', { token: 'other' }), (err, n) ->
      n.should.equal 0
      model.updates.length.should.equal 0
      done()

  it 'leaves another test, another lane and a closed assignment alone', (done) ->
    model = fakeAssignment([
      row('a1', 'u2', { token: 't1' })
      row('a2', 'u1', { token: 't1' }, { product: 'other' })
      row('a3', 'u1', { token: 't1' }, { state: 'CLOSE' })
    ])
    resolveAssignmentsForTriage model, triage('u1', { token: 't1' }), (err, n) ->
      n.should.equal 0
      model.updates.length.should.equal 0
      done()

  it 'closes several tests in one call, each by its own failure', (done) ->
    model = fakeAssignment([
      row('a1', 'u1', { token: 't1' })
      row('a2', 'u2', { error_message: 'boom' })
      row('a3', 'u3', { token: 'keep' })
    ])
    resolveAssignmentsForTriage model, [triage('u1', { token: 't1' }), triage('u2', { error_message: 'boom' }), triage('u3', { token: 'nope' })], (err, n) ->
      n.should.equal 2
      model.updates[0].filter._id.$in.should.have.members ['a1', 'a2']
      done()

  it 'does nothing for a triage without uid, product or type', (done) ->
    model = fakeAssignment([row('a1', 'u1', { token: 't1' })])
    resolveAssignmentsForTriage model, [{ failure: { token: 't1' } }, null], (err, n) ->
      n.should.equal 0
      model.updates.length.should.equal 0
      done()

  it 'reports a database error without closing anything', (done) ->
    resolveAssignmentsForTriage fakeAssignment([], { findFails: true }), triage('u1', { token: 't1' }), (err, n) ->
      err.message.should.equal 'db down'
      n.should.equal 0
      done()

  it 'reports a failed write', (done) ->
    model = fakeAssignment([row('a1', 'u1', { token: 't1' })], { updateFails: true })
    resolveAssignmentsForTriage model, triage('u1', { token: 't1' }), (err, n) ->
      err.message.should.equal 'write failed'
      done()
