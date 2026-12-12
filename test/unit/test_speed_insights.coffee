chai = require('chai')
chai.should()
{ computeSpeedInsights, speedOf, regressionOf } = require('../../src/utils/speed_insights')

DAY = 24 * 3600000
T0 = new Date('2026-03-10T00:00:00Z')
at = (days) -> new Date(T0.getTime() + days * DAY)
# the period is days 0..7, the baseline days -7..0
period = { since: at(0), until: at(7) }
run = (uid, ms, day, extra = {}) -> Object.assign({ uid: uid, name: "test #{uid}", product: 'shop', type: 'ui', buildStart: at(day), ms: ms }, extra)
many = (uid, ms, day, n, extra) -> (run(uid, ms, day, extra) for i in [1..n])
compute = (runs, extra = {}) -> computeSpeedInsights(runs, Object.assign({}, period, extra))

describe 'speed insights', ->

  describe 'speedOf', ->
    it 'uses 1s and 3s for an api lane: exactly 1s and exactly 3s are medium', ->
      [speedOf(999, 'api'), speedOf(1000, 'REST api'), speedOf(3000, 'api'), speedOf(3001, 'api')].should.eql ['fast', 'medium', 'medium', 'slow']

    it 'uses 30s and 60s for a ui lane: exactly 30s and exactly 60s are medium', ->
      [speedOf(29999, 'ui'), speedOf(30000, 'ui'), speedOf(60000, 'Web'), speedOf(60001, 'browser')].should.eql ['fast', 'medium', 'medium', 'slow']

    it 'reads the type like the UI: unknown or missing is api, a type naming both is ui', ->
      [speedOf(2000, undefined), speedOf(2000, 'mobile'), speedOf(2000, 'UI')].should.eql ['medium', 'medium', 'fast']

  describe 'measuring', ->
    it 'ignores runs with no, zero or negative duration', ->
      r = compute([run('a', 1000, 1), run('a', 0, 1), run('a', -5, 1), run('a', null, 1), run('a', NaN, 1)])
      [r.runsMeasured, r.testsMeasured].should.eql [1, 1]

    it 'counts only runs of builds inside the period, and the median and p90 by nearest rank', ->
      r = compute([run('a', 1000, 1), run('a', 2000, 2), run('a', 3000, 3), run('a', 4000, 4), run('a', 99999, 20), run('a', 500, -3)])
      [r.runsMeasured, r.medianMs, r.p90Ms].should.eql [4, 2000, 4000]

    it 'gives nulls for an empty period', ->
      r = compute([])
      [r.runsMeasured, r.testsMeasured, r.medianMs, r.p90Ms, r.slowerCount].should.eql [0, 0, null, null, 0]

    it 'narrows by product and type but keeps every lane in byLane', ->
      r = compute([run('a', 1000, 1), run('b', 1000, 1, { product: 'travel' })], { product: 'shop' })
      r.runsMeasured.should.equal 1
      r.byLane.map((l) -> l.product).sort().should.eql ['shop', 'travel']

  describe 'series', ->
    it 'has a bucket per day, zero filled, with null medians when empty', ->
      r = compute([run('a', 1000, 1), run('a', 3000, 1), run('a', 2000, 3)])
      r.series.granularity.should.equal 'day'
      r.series.buckets.length.should.equal 8
      r.series.buckets[1].should.eql { start: '2026-03-11', runs: 2, medianMs: 1000, p90Ms: 3000 }
      r.series.buckets[2].should.eql { start: '2026-03-12', runs: 0, medianMs: null, p90Ms: null }

  describe 'bySpeed', ->
    it 'puts each test by its median, with the thresholds of its lane type', ->
      r = compute([
        run('ui-fast', 5000, 1), run('ui-slow', 70000, 1)
        run('api-fast', 500, 1, { type: 'api' }), run('api-slow', 15000, 1, { type: 'api' }), run('api-medium', 2000, 1, { type: 'api' })
      ])
      r.bySpeed.should.eql { fast: 2, medium: 1, slow: 2 }

  describe 'regressions', ->
    it 'flags a test twice as slow with enough runs on both sides', ->
      r = compute(many('a', 4000, 2, 3).concat(many('a', 2000, -2, 3)))
      r.slowerCount.should.equal 1
      r.regressions.should.eql [{ uid: 'a', name: 'test a', product: 'shop', type: 'ui', baselineMs: 2000, currentMs: 4000, ratio: 2, runs: 3 }]

    it 'needs three runs in each period', ->
      compute(many('a', 4000, 2, 2).concat(many('a', 2000, -2, 3))).slowerCount.should.equal 0
      compute(many('a', 4000, 2, 3).concat(many('a', 2000, -2, 2))).slowerCount.should.equal 0

    it 'needs a ratio of 1.5 and one second more: both edges count, neither alone does', ->
      # 3000 vs 2000 is exactly 1.5 and exactly one second: flagged
      compute(many('a', 3000, 2, 3).concat(many('a', 2000, -2, 3))).slowerCount.should.equal 1
      # 2900 vs 2000 is 1.45
      compute(many('a', 2900, 2, 3).concat(many('a', 2000, -2, 3))).slowerCount.should.equal 0
      # 900 vs 500 is 1.8 but only 400 ms
      compute(many('a', 900, 2, 3).concat(many('a', 500, -2, 3))).slowerCount.should.equal 0

    it 'does not flag a test that got faster, or that has no baseline', ->
      compute(many('a', 1000, 2, 3).concat(many('a', 5000, -2, 3))).slowerCount.should.equal 0
      compute(many('a', 9000, 2, 3)).slowerCount.should.equal 0

    it 'compares the median, so one outlier run does not make a regression', ->
      cur = [run('a', 2000, 1), run('a', 2000, 2), run('a', 60000, 3)]
      compute(cur.concat(many('a', 2000, -2, 3))).slowerCount.should.equal 0

    it 'treats the baseline as the period of equal length before: a run before it is not counted', ->
      compute(many('a', 4000, 2, 3).concat(many('a', 2000, -10, 3))).slowerCount.should.equal 0

    it 'keeps the full count but lists 20 at most, biggest ratio first', ->
      runs = []
      for i in [1..25]
        runs = runs.concat many("t#{i}", 2000 + i * 1000, 2, 3), many("t#{i}", 1000, -2, 3)
      r = compute(runs)
      r.slowerCount.should.equal 25
      r.regressions.length.should.equal 20
      r.regressions[0].uid.should.equal 't25'

    it 'is counted per lane too', ->
      r = compute(many('a', 4000, 2, 3).concat(many('a', 2000, -2, 3)))
      r.byLane[0].slowerCount.should.equal 1

  describe 'slowest and byLane', ->
    it 'lists the slowest tests by median, 20 at most, and a row per lane', ->
      r = compute((run("t#{i}", i * 100, 1) for i in [1..25]).concat([run('x', 99000, 1, { type: 'api' })]))
      r.slowest.length.should.equal 20
      r.slowest[0].should.include { uid: 'x', medianMs: 99000, runs: 1 }
      r.byLane.length.should.equal 2
      r.byLane.filter((l) -> l.type is 'api')[0].should.include { testsMeasured: 1, medianMs: 99000, slowCount: 1 }

describe 'speed insights from a histogram', ->
  # a bin is 5% wide: ms is its middle, weight the runs in it
  { binMidpointMs } = require('../../src/utils/speed_insights')
  bin = (ms) -> Math.floor(Math.log(ms) / Math.log(1.05))
  hist = (uid, ms, day, n, extra) -> run(uid, binMidpointMs(bin(ms)), day, Object.assign({ weight: n }, extra))

  it 'puts a duration in a 5% bin whose middle is within 2.5% of it', ->
    for ms in [1, 999, 1000, 3000, 30000, 60000, 123456]
      (Math.abs(binMidpointMs(bin(ms)) - ms) / ms).should.be.below 0.026

  it 'counts runs by weight', ->
    r = compute([hist('a', 1000, 1, 5), hist('a', 2000, 2, 3)])
    [r.runsMeasured, r.testsMeasured].should.eql [8, 1]
    r.series.buckets[1].runs.should.equal 5

  it 'takes the weighted nearest rank for the median and p90, a tie going to the lower value', ->
    # 4 runs at about 1s and 4 at about 2s: the median is the 4th, the lower; p90 the 8th
    r = compute([hist('a', 1000, 1, 4), hist('a', 2000, 2, 4)])
    (Math.abs(r.medianMs - 1000) / 1000).should.be.below 0.03
    (Math.abs(r.p90Ms - 2000) / 2000).should.be.below 0.03
    # one more run in the upper bin moves the median there
    r2 = compute([hist('a', 1000, 1, 4), hist('a', 2000, 2, 5)])
    (Math.abs(r2.medianMs - 2000) / 2000).should.be.below 0.03

  it 'matches the exact path within 5% on the same runs', ->
    durations = (500 + i * 37 for i in [0...200])
    exact = compute(run('a', d, 1 + i % 5) for d, i in durations)
    grouped = {}
    (b = bin(d); (grouped[b] ?= { n: 0 }).n++) for d in durations
    histogram = (run('a', binMidpointMs(+b), 1, { weight: v.n }) for b, v of grouped)
    approx = compute(histogram)
    for key in ['medianMs', 'p90Ms']
      (Math.abs(approx[key] - exact[key]) / exact[key]).should.be.below 0.05
    approx.runsMeasured.should.equal exact.runsMeasured

  it 'counts the runs of a regression by weight: 3 runs in one row are enough, 2 are not', ->
    compute([hist('a', 4000, 2, 3), hist('a', 2000, -2, 3)]).slowerCount.should.equal 1
    compute([hist('a', 4000, 2, 2), hist('a', 2000, -2, 3)]).slowerCount.should.equal 0
    compute([hist('a', 4000, 2, 3), hist('a', 2000, -2, 2)]).slowerCount.should.equal 0

  it 'keeps the regression rule: a 1.2x change is not one, and 2x is', ->
    compute([hist('a', 4800, 2, 5), hist('a', 4000, -2, 5)]).slowerCount.should.equal 0
    compute([hist('a', 8000, 2, 5), hist('a', 4000, -2, 5)]).slowerCount.should.equal 1

  it 'gives each test its speed from the weighted median', ->
    # api lane: 1s and 3s limits; one test is mostly 500 ms with a few slow runs
    r = compute([hist('a', 500, 1, 9, { type: 'api' }), hist('a', 20000, 2, 1, { type: 'api' })])
    r.bySpeed.should.eql { fast: 1, medium: 0, slow: 0 }

  describe 'rows the database placed in a period', ->
    # day is the start of the viewer's day; a run was counted by its own start time, so a row on the day of
    # `since` can belong to either period and the row says which
    row = (uid, ms, day, period, n) -> run(uid, ms, day, { period: period, weight: n })

    it 'uses the period of the row, not the time of its day', ->
      # day 0 is the day of since (a run before since sits in the previous period, one after it in the current)
      r = compute([row('a', 4000, 0, 'current', 3), row('a', 2000, 0, 'previous', 3)])
      r.runsMeasured.should.equal 3
      r.slowerCount.should.equal 1

    it 'puts the rows of the first and last day in the first and last bucket of the series', ->
      r = compute([row('a', 1000, 0, 'current', 2), row('a', 1000, 7, 'current', 1)])
      [r.series.buckets[0].runs, r.series.buckets[7].runs].should.eql [2, 1]

    it 'does not count a previous-period row in the tiles or the series', ->
      r = compute([row('a', 1000, 0, 'previous', 5)])
      [r.runsMeasured, r.testsMeasured].should.eql [0, 0]

    it 'follows the viewer time zone for the bucket of a row', ->
      # a row on 11 March in UTC-5 (offset 300): the start of that local day is 05:00 UTC; the first bucket is 9 March, the local day of since
      r = compute([run('a', 1000, 1, { period: 'current', weight: 1, buildStart: new Date(at(1).getTime() + 5 * 3600000) })], { tzOffsetMin: 300 })
      r.series.buckets.map((b) -> b.runs).indexOf(1).should.equal 2
