chai = require('chai')
chai.should()
{ computeFlakyInsights } = require('../../src/utils/flaky_insights')

DAY = 24 * 3600000
T0 = new Date('2026-03-10T00:00:00Z')
at = (days) -> new Date(T0.getTime() + days * DAY)
# a test's runs from a string: P pass, F fail, one run a day
runs = (uid, pattern, extra = {}) ->
  (Object.assign({ uid: uid, name: "test #{uid}", product: 'shop', type: 'ui', buildStart: at(i), startTime: at(i), pass: ch is 'P' }, extra) for ch, i in pattern.split(''))

describe 'flaky insights', ->

  it 'counts flips between pass and fail from one run to the next', ->
    r = computeFlakyInsights(runs('a', 'PFPPF'))
    r.candidates[0].should.include { uid: 'a', runs: 5, failures: 2, flips: 3, flipRate: 0.75, failRate: 0.4 }

  it 'orders the runs by build start, whatever order they arrive in', ->
    shuffled = runs('a', 'PFPFP').reverse()
    computeFlakyInsights(shuffled).candidates[0].flips.should.equal 4

  it 'breaks a tie in build start with the start of the test itself', ->
    list = runs('a', 'PFPFP')
    list.forEach (r) -> r.buildStart = at(0)
    computeFlakyInsights(list.reverse()).candidates[0].flips.should.equal 4

  it 'needs five runs, two flips and a failure', ->
    r = computeFlakyInsights(runs('few', 'PFPF').concat(runs('oneflip', 'PPPFF'), runs('allpass', 'PPPPPP'), runs('ok', 'PFPFP')))
    r.testsConsidered.should.equal 3
    r.candidates.map((c) -> c.uid).should.eql ['ok']

  it 'does not count a test that nearly always fails', ->
    # 9 fails and 1 pass in 10 runs: fail rate 0.9, not a candidate; 8 of 10 is
    computeFlakyInsights(runs('a', 'FFFFPFFFFF')).flakyCount.should.equal 0
    computeFlakyInsights(runs('b', 'FPFFFPFFFF')).flakyCount.should.equal 1

  it 'keeps lanes apart: the same uid in two lanes is two tests', ->
    mixed = runs('a', 'PPPPP').concat(runs('a', 'FFFFF', { product: 'travel' }))
    computeFlakyInsights(mixed).testsConsidered.should.equal 2
    computeFlakyInsights(mixed).flakyCount.should.equal 0

  it 'sorts by flips, then flip rate, and keeps the full count past the list limit', ->
    all = runs('few', 'PFPFP').concat(runs('many', 'PFPFPFPFPF'), runs('rate', 'PFPFPPPPPPPPP'))
    r = computeFlakyInsights(all, { listLimit: 2 })
    r.flakyCount.should.equal 3
    r.candidates.map((c) -> c.uid).should.eql ['many', 'few']

  it 'reports when it last failed, and flags tests in quarantine without dropping them', ->
    r = computeFlakyInsights(runs('a', 'PFPFP'), { quarantinedKeys: { "shop\u0000ui\u0000a": true } })
    r.candidates[0].lastFailedAt.should.eql at(3)
    r.candidates[0].quarantined.should.equal true
    computeFlakyInsights(runs('a', 'PFPFP')).candidates[0].quarantined.should.equal false

  it 'is empty for no runs', ->
    computeFlakyInsights([]).should.eql { testsConsidered: 0, flakyCount: 0, candidates: [] }

describe 'flaky insights: recovered by retry', ->

  key = (uid, product = 'shop', type = 'ui') -> "#{product}\u0000#{type}\u0000#{uid}"
  # CoffeeScript 1 has no computed keys: { retryRecovered: counts([uid, builds], ...) }
  counts = (pairs...) ->
    o = {}
    o[key.apply(null, [].concat(p[0]))] = p[1] for p in pairs
    o

  it 'adds no new fields when the service sends no retry counts', ->
    r = computeFlakyInsights(runs('a', 'PFPFP'))
    r.should.not.have.property 'recoveredByRetry'
    r.candidates[0].should.not.have.property 'retryRecovered'

  it 'lists a test that fails its first attempt in every build, which is not a flip candidate', ->
    # first attempts: F in all 5 builds (fail rate 1, no flips); each build was green after a retry
    all = runs('retry', 'FFFFF')
    r = computeFlakyInsights(all, { retryRecovered: counts(['retry', 5]) })
    r.flakyCount.should.equal 0
    r.recoveredCount.should.equal 1
    r.recoveredByRetry[0].should.include { uid: 'retry', product: 'shop', type: 'ui', retryRecovered: 5, quarantined: false }

  it 'counts the recovered builds on a true flipper without listing it twice', ->
    r = computeFlakyInsights(runs('flip', 'PFPFP'), { retryRecovered: counts(['flip', 2]) })
    r.candidates[0].retryRecovered.should.equal 2
    r.recoveredByRetry.should.eql []

  it 'gives a candidate with no recovered builds a count of zero', ->
    r = computeFlakyInsights(runs('flip', 'PFPFP'), { retryRecovered: {} })
    r.candidates[0].retryRecovered.should.equal 0

  it 'ignores a single recovered build, which is noise', ->
    r = computeFlakyInsights(runs('once', 'PPPPP'), { retryRecovered: counts(['once', 1]) })
    r.recoveredByRetry.should.eql []

  it 'keeps a test that always fails out of the flip list even when retries recover it', ->
    r = computeFlakyInsights(runs('a', 'FFFFFFFFFF'), { retryRecovered: counts(['a', 10]) })
    r.flakyCount.should.equal 0
    r.recoveredByRetry.map((c) -> c.uid).should.eql ['a']

  it 'flags a recovered test that is in quarantine, and keeps lanes apart', ->
    q = {}
    q[key('q')] = true
    r = computeFlakyInsights([], { retryRecovered: counts(['q', 3], [['q', 'travel'], 4]), quarantinedKeys: q })
    r.recoveredByRetry.map((c) -> [c.product, c.retryRecovered, c.quarantined]).should.eql [['travel', 4, false], ['shop', 3, true]]

  it 'caps the recovered list at the list limit and keeps the full count', ->
    recovered = {}
    recovered[key("t#{i}")] = 2 + i for i in [0...5]
    r = computeFlakyInsights([], { retryRecovered: recovered, listLimit: 2 })
    r.recoveredCount.should.equal 5
    r.recoveredByRetry.map((c) -> c.uid).should.eql ['t4', 't3']
