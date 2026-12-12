chai   = require('chai')
should = chai.should()
{ computeUsage, warningLevel } = require('../../src/utils/db_usage')

GB = 1000 * 1000 * 1000

# the numbers pasted from production (tests collection) and a small builds collection
tests  = { size: 186971052294, storageSize: 204311781376, totalIndexSize: 6082510848 }
builds = { size: 40 * 1000 * 1000, storageSize: 12 * 1000 * 1000, totalIndexSize: 3 * 1000 * 1000 }

describe 'db_usage.computeUsage', ->

  it 'usage is the logical data size plus the indexes, not the file size', ->
    u = computeUsage(builds, tests, { db_storage_limit_mb: 200000 })
    u.dataSize.should.equal 186971052294 + 40e6 + 6082510848 + 3e6
    u.storageSize.should.equal 204311781376 + 12e6
    # 193.1 GB of 200 GB (96.55%); by file size it would read 105%
    u.usagePct.should.equal 96.5
    u.warningLevel.should.equal 'critical'

  it 'works out the ratio of file size to data size when none is stored', ->
    computeUsage(null, tests, null).ratio.should.equal 1.093

  it 'the ratio stored when retention was enabled wins over the current one', ->
    computeUsage(null, tests, { ratio: 0.4 }).ratio.should.equal 0.4

  it 'suggests a quota from a disk size: disk / ratio, less 5%', ->
    u = computeUsage(null, tests, { disk_limit_mb: 200000 })
    u.suggestedQuotaMb.should.equal Math.floor(200000 / 1.093 * 0.95)
    u.suggestedQuotaMb.should.be.within(173000, 174500)

  it 'has no suggestion without a disk size or without a ratio', ->
    should.equal computeUsage(null, tests, {}).suggestedQuotaMb, null
    should.equal computeUsage(null, null, { disk_limit_mb: 200000 }).suggestedQuotaMb, null

  it 'has no percentage and level ok when no quota is set', ->
    u = computeUsage(builds, tests, {})
    should.equal u.usagePct, null
    should.equal u.limitMb, null
    u.warningLevel.should.equal 'ok'

  it 'copes with missing collStats', ->
    u = computeUsage(null, null, { db_storage_limit_mb: 1000 })
    u.dataSize.should.equal 0
    u.usagePct.should.equal 0
    should.equal u.ratio, null

  it 'ignores values that are not positive numbers', ->
    u = computeUsage({ size: 'x', storageSize: -5, totalIndexSize: NaN }, { size: 10, storageSize: 10, totalIndexSize: 0 }, null)
    u.dataSize.should.equal 10

describe 'db_usage.warningLevel', ->

  it 'warn above 80%, critical above 95%, the limits themselves are still ok', ->
    warningLevel(80).should.equal 'ok'
    warningLevel(80.1).should.equal 'warn'
    warningLevel(95).should.equal 'warn'
    warningLevel(95.1).should.equal 'critical'
    warningLevel(120).should.equal 'critical'
    warningLevel(null).should.equal 'ok'
    warningLevel(0).should.equal 'ok'
