chai   = require('chai')
should = chai.should()
S = require('../../src/utils/scorecard')

counts = (o) -> Object.assign(S.emptyCounts(), o)

describe 'scorecard Toronto time', ->

  it 'reads a date as a Toronto day (EDT in October)', ->
    S.parseBound('from', '2026-10-25', false).toISOString().should.equal '2026-10-25T04:00:00.000Z'

  it 'reads a date as a Toronto day (EST in November)', ->
    S.parseBound('from', '2026-11-24', false).toISOString().should.equal '2026-11-24T05:00:00.000Z'

  it 'to is the end of the day (start of the next one)', ->
    S.parseBound('to', '2026-10-31', true).toISOString().should.equal '2026-11-01T04:00:00.000Z'

  it 'handles the day the clocks change (2026-11-01 has 25 hours)', ->
    a = S.parseBound('from', '2026-11-01', false)
    b = S.parseBound('to', '2026-11-01', true)
    ((b - a) / 3600000).should.equal 25

  it 'keeps a full ISO time as given', ->
    S.parseBound('from', '2026-10-25T12:00:00Z', false).toISOString().should.equal '2026-10-25T12:00:00.000Z'

  it 'rejects bad dates', ->
    (-> S.parseBound('from', '2026-02-31', false)).should.throw(/valid date/)
    (-> S.parseBound('to', 'nope', true)).should.throw(/valid date/)

  it 'puts a 01:30 Toronto run on the Toronto day, not the UTC day', ->
    # 2026-10-26 01:30 EDT = 05:30Z
    S.dayKey(new Date('2026-10-26T05:30:00Z')).should.equal '2026-10-26'
    # 2026-10-25 22:00 EDT = 02:00Z next day
    S.dayKey(new Date('2026-10-26T02:00:00Z')).should.equal '2026-10-25'

  it 'weeks run Sunday to Saturday', ->
    # Sat 2026-10-31 and Sun 2026-10-25 are in the same week, Sun 2026-11-01 starts the next
    S.weekKey(new Date('2026-10-31T12:00:00Z')).should.equal '2026-10-25'
    S.weekKey(new Date('2026-10-25T12:00:00Z')).should.equal '2026-10-25'
    S.weekKey(new Date('2026-11-01T12:00:00Z')).should.equal '2026-11-01'
    S.weekEndKey('2026-10-25').should.equal '2026-10-31'

describe 'scorecard startedInRange', ->
  range = { since: new Date('2026-11-15T05:00:00Z'), before: new Date('2026-11-16T05:00:00Z') }

  it 'since is inclusive, before is exclusive', ->
    S.startedInRange('2026-11-15T05:00:00Z', range).should.equal true
    S.startedInRange('2026-11-16T04:59:59Z', range).should.equal true
    S.startedInRange('2026-11-16T05:00:00Z', range).should.equal false
    S.startedInRange('2026-11-15T04:59:59Z', range).should.equal false

  it 'a night whose first lane starts before the window belongs to the earlier window', ->
    # first lane 22:06 Toronto on Nov 14 (03:06Z), a late lane 00:56 Toronto on Nov 15
    S.startedInRange('2026-11-15T03:06:00Z', range).should.equal false

  it 'open ended and missing ranges', ->
    S.startedInRange('2026-01-01T00:00:00Z', { since: null, before: null }).should.equal true
    S.startedInRange('2026-01-01T00:00:00Z', null).should.equal true
    S.startedInRange('2026-01-01T00:00:00Z', { since: new Date('2026-02-01T00:00:00Z'), before: null }).should.equal false

describe 'scorecard quarantineAppliesToBuild', ->
  build = { product: 'p', type: 't', browser: 'chrome', team: 'a', extras_key: '' }

  it 'blank scope applies to every lane of product + type', ->
    S.quarantineAppliesToBuild({ product: 'p', type: 't', scope: {} }, build).should.equal true

  it 'other product or type does not apply', ->
    S.quarantineAppliesToBuild({ product: 'x', type: 't', scope: {} }, build).should.equal false
    S.quarantineAppliesToBuild({ product: 'p', type: 'x', scope: {} }, build).should.equal false

  it 'a set scope field must equal the build', ->
    S.quarantineAppliesToBuild({ product: 'p', type: 't', scope: { browser: 'chrome' } }, build).should.equal true
    S.quarantineAppliesToBuild({ product: 'p', type: 't', scope: { browser: 'firefox' } }, build).should.equal false
    S.quarantineAppliesToBuild({ product: 'p', type: 't', scope: { extras_key: 'k=v' } }, build).should.equal false

describe 'scorecard withRates', ->

  it 'raw and quarantine-excluded rates', ->
    c = S.withRates(counts({ total: 100, pass: 80, fail: 20, quarantined_total: 10, quarantined_pass: 0, quarantined_fail: 10 }))
    c.pass_rate.should.equal 80
    # (80 - 0) / (100 - 10)
    c.pass_rate_excl_quarantine.should.equal 88.9

  it 'quarantined passes are taken out of both sides', ->
    c = S.withRates(counts({ total: 10, pass: 8, quarantined_total: 4, quarantined_pass: 2, quarantined_fail: 2 }))
    # (8 - 2) / (10 - 4)
    c.pass_rate_excl_quarantine.should.equal 100

  it 'exclude_skipped takes skips out of the totals', ->
    c = S.withRates(counts({ total: 10, pass: 6, skip: 2, fail: 2, quarantined_total: 2, quarantined_skip: 1, quarantined_fail: 1 }), true)
    c.counted_total.should.equal 8
    c.pass_rate.should.equal 75
    # (6 - 0) / (8 - 1)
    c.pass_rate_excl_quarantine.should.equal 85.7

  it 'null when nothing is left to count', ->
    c = S.withRates(counts({ total: 3, pass: 0, fail: 3, quarantined_total: 3, quarantined_fail: 3 }))
    should.equal c.pass_rate_excl_quarantine, null
    should.equal S.withRates(counts({})).pass_rate, null

describe 'scorecard rollup', ->
  lane = (product, type, o, extra = {}) -> Object.assign({ product, type }, counts(o), extra)
  cycle = (iso, lanes) -> { build_number: 1, start_time: iso, lanes }

  it 'sums a Sun–Sat week as sum(pass) / sum(total), not an average of rates', ->
    cycles = [
      cycle('2026-10-26T09:00:00Z', [lane('p', 'ui', { total: 100, pass: 90, fail: 10 })])
      cycle('2026-10-27T09:00:00Z', [lane('p', 'ui', { total: 10, pass: 5, fail: 5 })])
    ]
    out = S.rollup(cycles, 'week')
    out.length.should.equal 1
    out[0].period.should.equal '2026-10-25'
    out[0].to.should.equal '2026-10-31'
    out[0].cycles.should.equal 2
    out[0].pass_rate.should.equal 86.4
    out[0].groups.length.should.equal 1

  it 'splits weeks and days', ->
    cycles = [
      cycle('2026-10-31T12:00:00Z', [lane('p', 'ui', { total: 10, pass: 10 })])
      cycle('2026-11-01T12:00:00Z', [lane('p', 'ui', { total: 10, pass: 5 })])
    ]
    S.rollup(cycles, 'week').map((p) -> p.period).should.deep.equal ['2026-10-25', '2026-11-01']
    S.rollup(cycles, 'day').map((p) -> p.period).should.deep.equal ['2026-10-31', '2026-11-01']

  it 'groups UI and API apart and combines them', ->
    cycles = [cycle('2026-10-26T09:00:00Z', [
      lane('p', 'ui',  { total: 100, pass: 90, quarantined_total: 10, quarantined_fail: 10 })
      lane('p', 'api', { total: 50, pass: 50 })
    ])]
    p = S.rollup(cycles, 'day')[0]
    p.groups.map((g) -> g.type).should.deep.equal ['api', 'ui']
    p.groups[1].pass_rate_excl_quarantine.should.equal 100
    # combined: (140 - 0) / (150 - 10)
    p.pass_rate_excl_quarantine.should.equal 100
    p.pass_rate.should.equal 93.3

  it 'leaves lanes that did not run out of the totals and counts them', ->
    cycles = [cycle('2026-10-26T09:00:00Z', [
      lane('p', 'ui', { total: 10, pass: 10 })
      lane('p', 'ui', {}, { did_not_run: true })
    ])]
    p = S.rollup(cycles, 'day')[0]
    p.total.should.equal 10
    p.did_not_run_lanes.should.equal 1

describe 'scorecard failure analysis', ->
  fail = (buildId, uid, extra = {}) -> Object.assign({ buildId, product: 'p', type: 't', uid, name: 'test ' + uid }, extra)
  inv = (entries) ->
    m = new Map()
    entries.forEach(([uid, auto]) -> m.set(S.testKey('p', 't', uid), { auto: auto }))
    m

  it 'counts failures with an investigation as analyzed and the rest as not', ->
    out = S.classifyFailures([fail('b1', 'a'), fail('b1', 'b'), fail('b1', 'c')], {}, inv([['a', false], ['b', true]]))
    out.b1.failed_investigated.should.equal 2
    out.b1.failed_auto_triaged.should.equal 1
    out.b1.failed_unanalyzed.should.equal 1
    out.b1._unanalyzed.map((t) -> t.uid).should.deep.equal ['c']

  it 'leaves quarantined failures out of both counts', ->
    out = S.classifyFailures([fail('b1', 'a'), fail('b1', 'b')], { b1: new Set(['a']) }, inv([]))
    out.b1.failed_unanalyzed.should.equal 1
    out.b1.failed_investigated.should.equal 0

  it 'matches an investigation on product, type and uid', ->
    m = new Map([[S.testKey('other', 't', 'a'), { auto: false }]])
    S.classifyFailures([fail('b1', 'a')], {}, m).b1.failed_unanalyzed.should.equal 1

  it 'counts one test that fails in several builds once', ->
    lanes = [
      { _unanalyzed: [{ product: 'p', type: 't', uid: 'a', name: 'A' }, { product: 'p', type: 't', uid: 'b', name: 'B' }] }
      { _unanalyzed: [{ product: 'p', type: 't', uid: 'a', name: 'A' }] }
      { did_not_run: true, _unanalyzed: [{ product: 'p', type: 't', uid: 'z', name: 'Z' }] }
    ]
    d = S.distinctUnanalyzed(lanes)
    d.count.should.equal 2
    d.tests[0].uid.should.equal 'a'
    d.tests[0].failed_in.should.equal 2

  it 'caps the list but not the count', ->
    lanes = [{ _unanalyzed: [1..5].map((i) -> { product: 'p', type: 't', uid: 'u' + i, name: 'n' }) }]
    d = S.distinctUnanalyzed(lanes, 2)
    d.count.should.equal 5
    d.tests.length.should.equal 2

  it 'sums the analysis counts into periods only when they are there', ->
    plain = S.rollup([{ build_number: 1, start_time: '2026-10-26T09:00:00Z', lanes: [Object.assign({ product: 'p', type: 't' }, S.emptyCounts(), { total: 5, pass: 5 })] }], 'day')[0]
    should.not.exist plain.failed_unanalyzed
    should.not.exist plain.failed_unanalyzed_distinct
    lane = Object.assign({ product: 'p', type: 't', failed_investigated: 1, failed_auto_triaged: 0, failed_unanalyzed: 2, _unanalyzed: [{ product: 'p', type: 't', uid: 'a', name: 'A' }, { product: 'p', type: 't', uid: 'b', name: 'B' }] }, S.emptyCounts(), { total: 10, pass: 7, fail: 3 })
    cycles = [
      { build_number: 1, start_time: '2026-10-26T09:00:00Z', lanes: [lane] }
      { build_number: 2, start_time: '2026-10-27T09:00:00Z', lanes: [Object.assign({}, lane)] }
    ]
    p = S.rollup(cycles, 'week')[0]
    p.failed_unanalyzed.should.equal 4
    p.failed_investigated.should.equal 2
    p.failed_unanalyzed_distinct.should.equal 2
    p.groups[0].failed_unanalyzed.should.equal 4

describe 'scorecard splitIncomplete', ->
  cycle = (n, lanes, extra = {}) -> { build_number: n, start_time: '2026-11-2' + (n % 10) + 'T10:00:00Z', lanes: ([1..lanes].map((i) -> Object.assign({ team: 't' + i }, extra))) }

  it 'drops a partial or lone-lane run and keeps the complete nights', ->
    r = S.splitIncomplete([cycle(5, 5), cycle(4, 44), cycle(3, 44), cycle(2, 1), cycle(1, 44)])
    r.complete.map((c) -> c.build_number).should.deep.equal [4, 3, 1]
    r.skipped.map((s) -> s.build_number).should.deep.equal [5, 2]
    r.skipped[0].lanes.should.equal 5
    r.expected.should.equal 40

  it 'one missing lane of many is not enough to drop a night', ->
    r = S.splitIncomplete([cycle(3, 43), cycle(2, 44), cycle(1, 44)])
    r.skipped.length.should.equal 0

  it '90% of the fullest night is the line: 9 of 10 lanes is kept, 8 of 10 is dropped', ->
    S.splitIncomplete([cycle(2, 9), cycle(1, 10)]).skipped.length.should.equal 0
    S.splitIncomplete([cycle(2, 8), cycle(1, 10)]).skipped.map((s) -> s.build_number).should.deep.equal [2]

  it 'lanes that did not run do not count as ran', ->
    c = cycle(2, 10)
    c.lanes.forEach((l, i) -> if i >= 5 then l.did_not_run = true)
    r = S.splitIncomplete([c, cycle(1, 10)])
    r.skipped.map((s) -> s.build_number).should.deep.equal [2]

  it 'handles an empty list and a single cycle', ->
    S.splitIncomplete([]).complete.should.deep.equal []
    S.splitIncomplete([cycle(1, 3)]).complete.length.should.equal 1
