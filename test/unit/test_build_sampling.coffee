chai = require('chai')
chai.should()
{ sampleBuilds } = require('../../src/utils/build_sampling')

HOUR = 3600000
T0 = new Date('2026-03-10T00:00:00Z').getTime()
b = (n, hours, extra = {}) -> Object.assign({ _id: "b#{n}", product: 'shop', type: 'ui', start_time: new Date(T0 + hours * HOUR) }, extra)
ids = (list) -> list.map (x) -> x._id

describe 'build sampling', ->

  it 'is empty for no builds', ->
    sampleBuilds([]).should.eql []

  it 'keeps every build of a day that has no more than the limit', ->
    ids(sampleBuilds([b(1, 1), b(2, 2), b(3, 3)])).should.eql ['b1', 'b2', 'b3']

  it 'keeps the first and the last and spreads the rest evenly', ->
    list = (b(i, i) for i in [0...9])
    ids(sampleBuilds(list)).should.eql ['b0', 'b4', 'b8']
    ids(sampleBuilds((b(i, i) for i in [0...10]))).should.eql ['b0', 'b5', 'b9']

  it 'is the same whatever order the builds come in', ->
    list = (b(i, i) for i in [0...9])
    ids(sampleBuilds(list.slice().reverse())).should.eql ids(sampleBuilds(list))

  it 'keeps at most the limit per lane and day, each lane and day apart', ->
    list = []
    n = 0
    for product in ['shop', 'app']
      for day in [0, 1]
        list.push b(n++, day * 24 + i, { product: product }) for i in [0...8]
    sampleBuilds(list).length.should.equal 12

  it 'follows the day of the viewer, not UTC', ->
    # 22:00 and 23:00 UTC on the 10th are the 11th for a viewer ahead of UTC (offset -180), and 20:00 UTC the 10th too
    list = [b(1, 20), b(2, 22), b(3, 23), b(4, 24.5), b(5, 25)]
    # in UTC: day 10 holds b1, b2, b3 (3, all kept) and day 11 b4, b5
    sampleBuilds(list).length.should.equal 5
    # at offset -180 the day of the 10th ends at 21:00 UTC: b1 alone, then b2..b5 in the next day (4 -> 3 kept)
    sampleBuilds(list, { tzOffsetMin: -180 }).length.should.equal 4

  it 'takes a different limit when asked', ->
    sampleBuilds((b(i, i) for i in [0...9]), { perDay: 2 }).length.should.equal 2
    ids(sampleBuilds((b(i, i) for i in [0...9]), { perDay: 1 })).should.eql ['b0']
