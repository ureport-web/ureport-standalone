chai   = require('chai')
should = chai.should()
{ handledBreakdown, errorGroups, laneCounts, addLaneDeltas, normalizeMessage } = require('../../src/utils/failure_digest')

fail = (uid, error, extra = {}) -> Object.assign({ uid: uid, name: 'test ' + uid, error_message: error, handled: false }, extra)

describe 'failure_digest.handledBreakdown', ->

  it 'counts how failures were picked up', ->
    failures = [
      fail('a', 'x', { handled: true, quarantine: { rule_name: 'r' } })
      fail('b', 'x', { handled: true, assignment: { username: 'u' } })
      fail('c', 'x', { handled: true, investigated: { is_auto_triaged: false } })
      fail('d', 'x', { investigated: { is_auto_triaged: true } })
      fail('e', 'x')
    ]
    b = handledBreakdown(failures)
    b.total.should.equal 5
    b.quarantined.should.equal 1
    b.assigned.should.equal 1
    b.investigated_by_person.should.equal 1
    b.auto_triaged_only.should.equal 1
    b.unhandled.should.equal 2

describe 'failure_digest.errorGroups', ->

  it 'groups the same error, biggest first, with handled counts and sample tests', ->
    failures = [
      fail('a', 'Token  failed\n404', { handled: true })
      fail('b', 'Token failed 404')
      fail('c', 'Token failed 404', { handled: true })
      fail('d', 'Timeout')
    ]
    g = errorGroups(failures)
    g.total_groups.should.equal 2
    g.groups[0].error_message.should.equal 'Token failed 404'
    g.groups[0].count.should.equal 3
    g.groups[0].handled.should.equal 2
    g.groups[0].unhandled.should.equal 1
    g.groups[0].tests.map((t) -> t.uid).should.deep.equal ['a', 'b', 'c']

  it 'limits the groups and the sample tests', ->
    failures = (fail('u' + i, 'e' + (i % 4)) for i in [0...12])
    g = errorGroups(failures, 2, 200, 1)
    g.total_groups.should.equal 4
    g.groups.length.should.equal 2
    g.groups[0].tests.length.should.equal 1

  it 'names failures without a message', ->
    errorGroups([fail('a', null)]).groups[0].error_message.should.equal '(no error message)'

describe 'failure_digest.errorGroups ids, owners and paging', ->

  it 'puts the same error with different session ids in one group', ->
    failures = [
      fail('a', 'Token failed (session a1b2c3d4e5f6a7b8c9, 404)')
      fail('b', 'Token failed (session 9f8e7d6c5b4a3f2e1d, 404)')
      fail('c', 'Token failed (session 123e4567-e89b-12d3-a456-426614174000, 404)')
    ]
    g = errorGroups(failures)
    g.total_groups.should.equal 1
    g.groups[0].count.should.equal 3

  it 'keeps ordinary words and short numbers', ->
    normalizeMessage('Timeout 120s waiting for AlternativeDepartureOffersPage').should.equal 'Timeout 120s waiting for AlternativeDepartureOffersPage'
    normalizeMessage('expected 1 got 2 after 3 attempts').should.equal 'expected 1 got 2 after 3 attempts'

  it 'lists lanes, owner groups and teams of a group', ->
    failures = [
      fail('a', 'Boom', { failed_in_lanes: [{ label: 'A/CHROME' }], groups: { Owner: ['Team A'] }, relations: { teams: ['t1'] } })
      fail('b', 'Boom', { failed_in_lanes: [{ label: 'A/CHROME' }, { label: 'B/SAFARI' }], groups: { Owner: ['Team A', 'Team B'] }, relations: { teams: ['t1', 't2'] } })
    ]
    g = errorGroups(failures).groups[0]
    g.lanes.should.deep.equal ['A/CHROME', 'B/SAFARI']
    g.groups.should.deep.equal { Owner: ['Team A', 'Team B'] }
    g.teams.should.deep.equal ['t1', 't2']

  it 'pages with offset', ->
    failures = (fail('u' + i, 'e' + i) for i in [0...5])
    g = errorGroups(failures, 2, 200, 3, 4)
    g.total_groups.should.equal 5
    g.groups.length.should.equal 1

describe 'failure_digest.laneCounts', ->

  it 'counts new failures and unhandled ones per lane', ->
    failures = [
      fail('a', 'x', { failed_in_lanes: [{ label: 'A', url: 'u1' }], handled: true })
      fail('b', 'x', { failed_in_lanes: [{ label: 'A', url: 'u1' }, { label: 'B', url: 'u2' }] })
      fail('c', 'x', { failed_in_lanes: [{ label: 'B', url: 'u2' }] })
    ]
    counts = laneCounts(failures)
    counts.map((c) -> [c.lane, c.new_failures, c.unhandled]).should.deep.equal [['A', 2, 1], ['B', 2, 2]]
    counts[0].url.should.equal 'u1'

describe 'failure_digest.addLaneDeltas', ->

  lane = (team, rate) -> { product: 'P', type: 'UI', team: team, browser: 'CHROME', build_number: 0, pass_rate: rate }

  it 'compares each lane with the same lane in the older cycle', ->
    cycles = [
      { build_number: 2, combined: { pass_rate: 90 }, lanes: [Object.assign(lane('A', 80), { build_number: 2 }), Object.assign(lane('B', 100), { build_number: 2 })] }
      { build_number: 1, combined: { pass_rate: 88.5 }, lanes: [Object.assign(lane('A', 76.9), { build_number: 1 })] }
    ]
    addLaneDeltas(cycles)
    cycles[0].lanes[0].pass_rate_delta.should.equal 3.1
    cycles[0].lanes[0].previous_pass_rate.should.equal 76.9
    cycles[0].lanes[0].previous_build_number.should.equal 1
    should.equal cycles[0].lanes[1].pass_rate_delta, null
    cycles[0].combined.pass_rate_delta.should.equal 1.5
    should.equal cycles[1].lanes[0].pass_rate_delta, null
    should.equal cycles[1].combined.pass_rate_delta, null
