chai   = require('chai')
should = chai.should()

{ matchesScope, evaluateThreshold, filterByNamePattern, hasConsecutivePasses, extrasToKey, buildUpsertOp } = require('../../src/utils/quarantine_evaluator')

# ---------------------------------------------------------------------------
# matchesScope
# ---------------------------------------------------------------------------
describe 'matchesScope', ->

  it 'matches when scope is empty (all builds accepted)', ->
    rule  = { scope: {} }
    build = { product: 'Prod', type: 'Web' }
    matchesScope(rule, build).should.equal true

  it 'matches when scope is undefined', ->
    rule  = {}
    build = { product: 'Prod', type: 'Web' }
    matchesScope(rule, build).should.equal true

  it 'matches when all specified scope fields equal build fields', ->
    rule  = { scope: { version: 'v2', stage: 'regression' } }
    build = { version: 'v2', stage: 'regression', platform: 'Chrome' }
    matchesScope(rule, build).should.equal true

  it 'does not match when one scope field differs', ->
    rule  = { scope: { version: 'v2', stage: 'regression' } }
    build = { version: 'v3', stage: 'regression' }
    matchesScope(rule, build).should.equal false

  it 'matches when scope field is set and build field equals it (partial scope)', ->
    rule  = { scope: { platform: 'Chrome' } }
    build = { platform: 'Chrome', version: 'v1' }
    matchesScope(rule, build).should.equal true

  it 'does not match when scope field is set and build field is absent', ->
    rule  = { scope: { platform: 'Chrome' } }
    build = {}
    matchesScope(rule, build).should.equal false

# ---------------------------------------------------------------------------
# filterByNamePattern
# ---------------------------------------------------------------------------
describe 'filterByNamePattern', ->

  uids = ['tests/login/test_login', 'tests/checkout/test_pay', 'tests/login/test_logout']

  it 'returns all UIDs when namePattern is falsy', ->
    filterByNamePattern(uids, null).should.deep.equal uids
    filterByNamePattern(uids, '').should.deep.equal uids
    filterByNamePattern(uids, undefined).should.deep.equal uids

  it 'filters UIDs matching the pattern (case-insensitive)', ->
    result = filterByNamePattern(uids, 'Login')
    result.should.deep.equal ['tests/login/test_login', 'tests/login/test_logout']

  it 'returns empty array when no UID matches', ->
    result = filterByNamePattern(uids, 'billing')
    result.should.deep.equal []

  it 'supports regex anchors and special characters', ->
    result = filterByNamePattern(uids, '^tests/checkout')
    result.should.deep.equal ['tests/checkout/test_pay']

  it 'throws on invalid regex', ->
    (-> filterByNamePattern(uids, '[invalid')).should.throw()

# ---------------------------------------------------------------------------
# evaluateThreshold — total mode
# ---------------------------------------------------------------------------
describe 'evaluateThreshold — total mode', ->

  buildIds = ['b1', 'b2', 'b3', 'b4', 'b5']

  mkResults = (uid, failedBuilds) ->
    buildIds.map (bid) ->
      { uid: uid, build: bid, failed: if failedBuilds.indexOf(bid) >= 0 then 1 else 0 }

  it 'quarantines UID when fail count meets threshold', ->
    results = mkResults('uid-A', ['b1', 'b2', 'b3'])
    out = evaluateThreshold({ mode: 'total', failures: 3 }, results, buildIds)
    out.length.should.equal 1
    out[0].uid.should.equal 'uid-A'
    out[0].failCount.should.equal 3

  it 'does not quarantine UID when fail count is below threshold', ->
    # failCount=1: 1+1=2 < 3 — not quarantined
    results = mkResults('uid-A', ['b1'])
    out = evaluateThreshold({ mode: 'total', failures: 3 }, results, buildIds)
    out.length.should.equal 0

  it 'handles multiple UIDs independently', ->
    resultsA = mkResults('uid-A', ['b1', 'b2', 'b3'])
    resultsB = mkResults('uid-B', ['b1'])
    out = evaluateThreshold({ mode: 'total', failures: 3 }, resultsA.concat(resultsB), buildIds)
    out.length.should.equal 1
    out[0].uid.should.equal 'uid-A'

  it 'quarantines all UIDs that individually meet the threshold', ->
    resultsA = mkResults('uid-A', ['b1', 'b2', 'b3'])
    resultsB = mkResults('uid-B', ['b1', 'b2', 'b3', 'b4'])
    out = evaluateThreshold({ mode: 'total', failures: 3 }, resultsA.concat(resultsB), buildIds)
    out.length.should.equal 2

  it 'returns empty array when results are empty', ->
    out = evaluateThreshold({ mode: 'total', failures: 3 }, [], buildIds)
    out.length.should.equal 0

  it 'counts SKIP as a failure (failed=1 in results)', ->
    results = [
      { uid: 'uid-A', build: 'b1', failed: 1 }
      { uid: 'uid-A', build: 'b2', failed: 1 }
      { uid: 'uid-A', build: 'b3', failed: 1 }
    ]
    out = evaluateThreshold({ mode: 'total', failures: 3 }, results, ['b1', 'b2', 'b3'])
    out.length.should.equal 1

# ---------------------------------------------------------------------------
# evaluateThreshold — consecutive mode
# ---------------------------------------------------------------------------
describe 'evaluateThreshold — consecutive mode', ->

  buildIds = ['b1', 'b2', 'b3', 'b4', 'b5'] # most-recent-first

  mkResults = (uid, failedBuilds) ->
    buildIds.map (bid) ->
      { uid: uid, build: bid, failed: if failedBuilds.indexOf(bid) >= 0 then 1 else 0 }

  it 'quarantines UID with a consecutive streak meeting threshold', ->
    # b1, b2, b3 all failed (most-recent-first streak of 3)
    results = mkResults('uid-A', ['b1', 'b2', 'b3'])
    out = evaluateThreshold({ mode: 'consecutive', failures: 3 }, results, buildIds)
    out.length.should.equal 1
    out[0].uid.should.equal 'uid-A'
    out[0].failCount.should.equal 3

  it 'does not quarantine UID when streak is broken before reaching threshold', ->
    # b1 pass, b2 fail, b3 fail — streak starts at 0 since b1 is most recent
    results = mkResults('uid-A', ['b2', 'b3'])
    out = evaluateThreshold({ mode: 'consecutive', failures: 3 }, results, buildIds)
    out.length.should.equal 0

  it 'does not quarantine UID when streak length is below threshold', ->
    # streak=1: 1+1=2 < 3 — not quarantined
    results = mkResults('uid-A', ['b1'])
    out = evaluateThreshold({ mode: 'consecutive', failures: 3 }, results, buildIds)
    out.length.should.equal 0

  it 'ignores failures after a pass in the streak (streak resets at first pass)', ->
    # b1 fail, b2 pass resets streak; b3,b4,b5 failures are ignored — streak is only 1
    results = mkResults('uid-A', ['b1', 'b3', 'b4', 'b5'])
    out = evaluateThreshold({ mode: 'consecutive', failures: 3 }, results, buildIds)
    out.length.should.equal 0

  it 'streak of exactly 1 does not quarantine when threshold is 3', ->
    results = mkResults('uid-A', ['b1'])
    out = evaluateThreshold({ mode: 'consecutive', failures: 3 }, results, buildIds)
    out.length.should.equal 0

  it 'returns empty array when results are empty', ->
    out = evaluateThreshold({ mode: 'consecutive', failures: 3 }, [], buildIds)
    out.length.should.equal 0

  it 'handles multiple UIDs: only those with sufficient streak are quarantined', ->
    resultsA = mkResults('uid-A', ['b1', 'b2', 'b3']) # streak 3 — quarantine
    resultsB = mkResults('uid-B', ['b1'])              # streak 1 — skip
    out = evaluateThreshold({ mode: 'consecutive', failures: 3 }, resultsA.concat(resultsB), buildIds)
    out.length.should.equal 1
    out[0].uid.should.equal 'uid-A'

  it 'handles UID with no results in any qualifying build', ->
    out = evaluateThreshold({ mode: 'consecutive', failures: 1 }, [], buildIds)
    out.length.should.equal 0

# ---------------------------------------------------------------------------
# evaluateThreshold — ratio mode
# ---------------------------------------------------------------------------
describe 'evaluateThreshold — ratio mode', ->

  tenBuildIds = ['b1','b2','b3','b4','b5','b6','b7','b8','b9','b10']

  mkResults = (uid, failedBuilds) ->
    tenBuildIds.map (bid) ->
      { uid: uid, build: bid, failed: if failedBuilds.indexOf(bid) >= 0 then 1 else 0 }

  it 'quarantines UID when fail rate exceeds threshold (4/10 = 40% >= 30%)', ->
    results = mkResults('uid-A', ['b1', 'b2', 'b3', 'b4'])
    out = evaluateThreshold({ mode: 'ratio', fail_rate: 30 }, results, tenBuildIds)
    out.length.should.equal 1
    out[0].uid.should.equal 'uid-A'

  it 'does not quarantine UID when fail rate is below threshold (2/10 = 20% < 30%)', ->
    results = mkResults('uid-A', ['b1', 'b2'])
    out = evaluateThreshold({ mode: 'ratio', fail_rate: 30 }, results, tenBuildIds)
    out.length.should.equal 0

  it 'quarantines UID at exact threshold boundary (3/10 = 30% >= 30%)', ->
    results = mkResults('uid-A', ['b1', 'b2', 'b3'])
    out = evaluateThreshold({ mode: 'ratio', fail_rate: 30 }, results, tenBuildIds)
    out.length.should.equal 1

  it 'returns empty when fail_rate is 0 (disabled guard)', ->
    results = mkResults('uid-A', ['b1', 'b2', 'b3', 'b4'])
    out = evaluateThreshold({ mode: 'ratio', fail_rate: 0 }, results, tenBuildIds)
    out.length.should.equal 0

  it 'returns empty when qualifyingBuildIds is empty', ->
    results = mkResults('uid-A', ['b1', 'b2', 'b3'])
    out = evaluateThreshold({ mode: 'ratio', fail_rate: 30 }, results, [])
    out.length.should.equal 0

  it 'handles multiple UIDs: only those at or above threshold are quarantined', ->
    resultsA = mkResults('uid-A', ['b1', 'b2', 'b3', 'b4']) # 40% — quarantine
    resultsB = mkResults('uid-B', ['b1', 'b2'])              # 20% — skip
    out = evaluateThreshold({ mode: 'ratio', fail_rate: 30 }, resultsA.concat(resultsB), tenBuildIds)
    out.length.should.equal 1
    out[0].uid.should.equal 'uid-A'

# ---------------------------------------------------------------------------
# evaluateThreshold — mode field in results
# ---------------------------------------------------------------------------
describe 'evaluateThreshold — mode field in results', ->

  buildIds = ['b1', 'b2', 'b3', 'b4', 'b5']
  tenBuildIds = ['b1','b2','b3','b4','b5','b6','b7','b8','b9','b10']

  mkResults = (uid, failedBuilds, pool) ->
    pool.map (bid) ->
      { uid: uid, build: bid, failed: if failedBuilds.indexOf(bid) >= 0 then 1 else 0 }

  it "total mode item carries mode: 'total'", ->
    results = mkResults('uid-A', ['b1', 'b2', 'b3'], buildIds)
    out = evaluateThreshold({ mode: 'total', failures: 3 }, results, buildIds)
    out.length.should.equal 1
    out[0].mode.should.equal 'total'

  it "consecutive mode item carries mode: 'consecutive'", ->
    results = mkResults('uid-A', ['b1', 'b2', 'b3'], buildIds)
    out = evaluateThreshold({ mode: 'consecutive', failures: 3 }, results, buildIds)
    out.length.should.equal 1
    out[0].mode.should.equal 'consecutive'

  it "ratio mode item carries mode: 'ratio'", ->
    results = mkResults('uid-A', ['b1', 'b2', 'b3', 'b4'], tenBuildIds)
    out = evaluateThreshold({ mode: 'ratio', fail_rate: 30 }, results, tenBuildIds)
    out.length.should.equal 1
    out[0].mode.should.equal 'ratio'

# ---------------------------------------------------------------------------
# hasConsecutivePasses
# ---------------------------------------------------------------------------
describe 'hasConsecutivePasses', ->

  mkPassResults = (uid, passBuilds, failBuilds = []) ->
    results = []
    passBuilds.forEach (bid) -> results.push { build: bid, failed: 0 }
    failBuilds.forEach (bid) -> results.push { build: bid, failed: 1 }
    results

  buildIds = ['b1', 'b2', 'b3', 'b4', 'b5']

  it 'returns true when last N builds all pass', ->
    results = mkPassResults('uid-A', ['b1', 'b2', 'b3'])
    hasConsecutivePasses(results, buildIds, 3).should.equal true

  it 'returns false when streak is shorter than required', ->
    results = mkPassResults('uid-A', ['b1', 'b2'])
    hasConsecutivePasses(results, buildIds, 3).should.equal false

  it 'returns false when most-recent build is a fail', ->
    results = mkPassResults('uid-A', ['b2', 'b3'], ['b1'])
    hasConsecutivePasses(results, buildIds, 2).should.equal false

  it 'skips builds where test did not run (no result)', ->
    # b1 pass, b2 missing (skipped), b3 pass — streak counts b1 and b3 = 2
    results = mkPassResults('uid-A', ['b1', 'b3'])
    hasConsecutivePasses(results, buildIds, 2).should.equal true

  it 'streak breaks on FAIL even with missing builds before it', ->
    # b1 pass, b2 missing, b3 fail — streak is only 1 (b1), then b2 skipped, b3 breaks
    results = mkPassResults('uid-A', ['b1'], ['b3'])
    hasConsecutivePasses(results, buildIds, 2).should.equal false

  it 'returns false when no results at all', ->
    hasConsecutivePasses([], buildIds, 1).should.equal false

  it 'returns true when all builds are missing except enough passes', ->
    # only b5 has a result (pass) — required 1
    results = mkPassResults('uid-A', ['b5'])
    hasConsecutivePasses(results, buildIds, 1).should.equal true

# ---------------------------------------------------------------------------
# extrasToKey
# ---------------------------------------------------------------------------
describe 'extrasToKey', ->

  it 'returns empty string for empty object', ->
    extrasToKey({}).should.equal ''

  it 'returns empty string for null/undefined', ->
    extrasToKey(null).should.equal ''
    extrasToKey(undefined).should.equal ''

  it 'single entry', ->
    extrasToKey({ region: 'us-east' }).should.equal 'region=us-east'

  it 'sorts keys alphabetically', ->
    extrasToKey({ z: '2', a: '1' }).should.equal 'a=1|z=2'

  it 'skips falsy values', ->
    extrasToKey({ region: 'us-east', empty: '' }).should.equal 'region=us-east'

  it 'handles Mongoose Map input', ->
    extrasToKey(new Map([['region', 'us-east']])).should.equal 'region=us-east'

  it 'Map with multiple entries sorted', ->
    extrasToKey(new Map([['z', '2'], ['a', '1']])).should.equal 'a=1|z=2'

# ---------------------------------------------------------------------------
# matchesScope — extras
# ---------------------------------------------------------------------------
describe 'matchesScope — extras', ->

  it 'matches when rule has extras and build has matching extras (Mongoose Map)', ->
    rule  = { scope: { extras: { region: 'us-east' } } }
    build = { extras: new Map([['region', 'us-east']]) }
    matchesScope(rule, build).should.equal true

  it 'does not match when rule has extras and build extras value differs', ->
    rule  = { scope: { extras: { region: 'us-east' } } }
    build = { extras: new Map([['region', 'eu-west']]) }
    matchesScope(rule, build).should.equal false

  it 'does not match when rule has extras and build has no extras field', ->
    rule  = { scope: { extras: { region: 'us-east' } } }
    build = {}
    matchesScope(rule, build).should.equal false

  it 'matches when rule has no extras and build has extras (no filter = match all)', ->
    rule  = { scope: {} }
    build = { extras: new Map([['region', 'us-east']]) }
    matchesScope(rule, build).should.equal true

  it 'matches when rule has extras as plain object (rule.scope case)', ->
    rule  = { scope: { extras: { region: 'us-east' } } }
    build = { extras: { region: 'us-east' } }
    matchesScope(rule, build).should.equal true

  it 'does not match when rule has extras but build has empty Map', ->
    rule  = { scope: { extras: { region: 'us-east' } } }
    build = { extras: new Map() }
    matchesScope(rule, build).should.equal false

  it 'matches when rule extras has empty string value (treated as no filter)', ->
    rule  = { scope: { extras: { region: '' } } }
    build = { extras: new Map([['region', 'eu-west']]) }
    matchesScope(rule, build).should.equal true

  it 'checks predefined AND extras — fails predefined even if extras match', ->
    rule  = { scope: { stage: 'prod', extras: { region: 'us-east' } } }
    build = { stage: 'staging', extras: new Map([['region', 'us-east']]) }
    matchesScope(rule, build).should.equal false

# ---------------------------------------------------------------------------
# buildUpsertOp — quarantined_at marks the start of a stay
# ---------------------------------------------------------------------------
describe 'buildUpsertOp', ->
  build = { product: 'checkout-service', type: 'nightly-regression' }
  rule  = { _id: 'r1', name: 'Total failures >= 3' }
  item  = { uid: 'checkout > pay with saved card', failCount: 4, mode: 'total' }
  op = (existingDoc, overrideCycle = 1) ->
    buildUpsertOp(existingDoc, item, build, rule, {}, 10, overrideCycle)

  it 'sets quarantined_at when the test is quarantined for the first time', ->
    op(null).$set.quarantined_at.should.be.an.instanceof Date

  it 'keeps quarantined_at while the test stays quarantined, so the start date does not drift', ->
    existing = { is_active: true, cycle: 1, quarantined_at: new Date('2026-11-01T00:00:00Z') }
    result = op(existing)
    result.$set.should.not.have.property 'quarantined_at'
    result.$set.should.not.have.property 'cycle'

  it 'still refreshes the rule and the fail counts of an active record', ->
    result = op({ is_active: true, cycle: 1 })
    result.$set.rule_name.should.equal 'Total failures >= 3'
    result.$set.fail_snapshot.should.equal 4
    result.$set.build_snapshot.should.equal 10

  it 'sets a new quarantined_at and the next cycle when a resolved test is quarantined again', ->
    result = op({ is_active: false, cycle: 2, quarantined_at: new Date('2026-10-01T00:00:00Z') })
    result.$set.quarantined_at.should.be.an.instanceof Date
    result.$set.quarantined_at.getTime().should.be.above new Date('2026-10-01T00:00:00Z').getTime()
    result.$set.cycle.should.equal 3
    result.$unset.should.have.property 'resolved_at'

  it 'restores the cycle count from history when the live record was deleted by the TTL', ->
    result = op(null, 4)
    result.$setOnInsert.cycle.should.equal 4

