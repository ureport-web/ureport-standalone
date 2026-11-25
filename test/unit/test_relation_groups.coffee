chai = require('chai')
chai.should()
{ computeByGroup, groupNamesOf, indexRelations, isValidGroupBy } = require('../../src/utils/relation_groups')

row = (uid, extra = {}) -> Object.assign({ uid: uid, product: 'shop', type: 'ui' }, extra)
rel = (uid, fields) -> Object.assign({ uid: uid, product: 'shop', type: 'ui' }, fields)

describe 'relation groups', ->

  describe 'groupNamesOf', ->
    it 'reads a list of { name } objects, a list of strings, one object and one string', ->
      groupNamesOf([{ name: 'A' }, { name: 'B' }]).should.eql ['A', 'B']
      groupNamesOf(['A', 'B']).should.eql ['A', 'B']
      groupNamesOf({ name: 'A' }).should.eql ['A']
      groupNamesOf('A').should.eql ['A']

    it 'trims, drops repeats and empty values, and gives nothing for missing or odd values', ->
      groupNamesOf([' A ', 'A', '', null, { name: ' ' }, { other: 1 }, 5]).should.eql ['A']
      groupNamesOf(null).should.eql []
      groupNamesOf(undefined).should.eql []
      groupNamesOf({}).should.eql []

  it 'knows the two groupings', ->
    [isValidGroupBy('team'), isValidGroupBy('component'), isValidGroupBy('tag'), isValidGroupBy(undefined)].should.eql [true, true, false, false]

  describe 'computeByGroup', ->
    relMap = indexRelations([
      rel('t1', { teams: [{ name: 'Checkout' }], components: [{ name: 'Cart' }, { name: 'Pay' }] })
      rel('t2', { teams: [{ name: 'Checkout' }, { name: 'Search' }] })
      rel('t3', { teams: [] })
    ])

    it 'counts current and in-period rows per team, a test with two teams under both', ->
      r = computeByGroup([row('t1'), row('t2')], [row('t2')], relMap, 'team')
      r.by.should.equal 'team'
      r.rows.should.eql [{ group: 'Checkout', current: 2, inPeriod: 1 }, { group: 'Search', current: 1, inPeriod: 1 }]

    it 'puts a test with no value, no relation or an empty list under (none), after real names on a tie', ->
      r = computeByGroup([row('t3'), row('nope'), row('t1')], [], relMap, 'team')
      r.rows.should.eql [{ group: '(none)', current: 2, inPeriod: 0 }, { group: 'Checkout', current: 1, inPeriod: 0 }]
      r2 = computeByGroup([row('t3'), row('t1')], [], relMap, 'team')
      r2.rows.map((x) -> x.group).should.eql ['Checkout', '(none)']

    it 'reads components for component', ->
      computeByGroup([row('t1')], [], relMap, 'component').rows.map((x) -> x.group).should.eql ['Cart', 'Pay']

    it 'does not mix a relation of another lane with the same uid', ->
      other = indexRelations([{ uid: 't1', product: 'other', type: 'ui', teams: [{ name: 'Elsewhere' }] }])
      computeByGroup([row('t1')], [], other, 'team').rows.should.eql [{ group: '(none)', current: 1, inPeriod: 0 }]

    it 'keeps 15 groups at most', ->
      rels = (rel("u#{i}", { teams: ["T#{i}"] }) for i in [1..20])
      rows = (row("u#{i}") for i in [1..20])
      computeByGroup(rows, [], indexRelations(rels), 'team').rows.length.should.equal 15
