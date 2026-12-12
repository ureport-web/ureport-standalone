express = require('express')
router = express.Router()
mongoose = require('mongoose')
bsonLib = require('bson')
bsonInst = new bsonLib.BSON()
AccessControl = require('../utils/ac_grants')
{ requireRole } = require('../utils/route_guards')

Build = require('../models/build')
Test  = require('../models/test')
SystemSetting = require('../models/system_setting')
{ computeUsage } = require('../utils/db_usage')

TRACKED = ['builds', 'tests']
BATCH_SIZE  = 200
CONCURRENCY = 5
SAMPLE_SIZE = 300

# On-disk bytes per document averaged across the whole collection.
# storageSize = total compressed on-disk bytes; count = total document count.
# Stable and consistent with the totals shown on the stats page.
perDocDiskBytes = (stats) ->
  return 0 unless stats?.count > 0
  stats.storageSize / stats.count

# Derive compression ratio for pass-steps BSON delta calculation only.
# collStats.size = total uncompressed logical bytes; storageSize = compressed on-disk.
compressionRatio = (stats) ->
  return 1 unless stats?.size > 0
  ratio = stats.storageSize / stats.size
  Math.min(1, Math.max(0.05, ratio))

countTestsForBuilds = (buildIds) ->
  return Promise.resolve(0) unless buildIds.length

  batches = []
  i = 0
  while i < buildIds.length
    batches.push(buildIds.slice(i, i + BATCH_SIZE))
    i += BATCH_SIZE

  total = 0
  runGroup = (start) ->
    if start >= batches.length
      return Promise.resolve(total)
    group = batches.slice(start, start + CONCURRENCY)
    Promise.all(group.map (batch) -> Test.countDocuments({ build: { $in: batch } }).exec())
    .then (counts) ->
      total += counts.reduce ((s, c) -> s + c), 0
      runGroup(start + CONCURRENCY)
  runGroup(0)

formatBytes = (bytes) ->
  return 'N/A' unless bytes? and bytes >= 0
  if bytes < 1000
    "#{bytes} B"
  else if bytes < 1000 * 1000
    "#{(bytes / 1000).toFixed(1)} KB"
  else if bytes < 1000 * 1000 * 1000
    "#{(bytes / (1000 * 1000)).toFixed(2)} MB"
  else
    "#{(bytes / (1000 * 1000 * 1000)).toFixed(2)} GB"

router.get '/stats', (req, res, next) ->
  if (!AccessControl.canAccessReadAny(req.user.role, 'setting'))
    return res.status(403).json({ error: "You don't have permission to perform this action" })

  db = mongoose.connection.db

  Promise.all([
    db.command({ collStats: 'builds' }).catch -> null
    db.command({ collStats: 'tests'  }).catch -> null
    SystemSetting.findOne({ name: 'SYSTEM_SETTING' }).select('data_retention').lean().exec().catch -> null
  ]).then ([buildStats, testStats, systemSetting]) ->
    buildCount      = buildStats?.count          or 0
    testCount       = testStats?.count           or 0
    buildStorage    = buildStats?.storageSize    or 0
    testStorage     = testStats?.storageSize     or 0
    buildIndexSize  = buildStats?.totalIndexSize or 0
    testIndexSize   = testStats?.totalIndexSize  or 0

    res.json
      collections: [
        { name: 'builds', count: buildCount, storageSize: buildStorage, sizeFormatted: formatBytes(buildStorage), indexSize: buildIndexSize, indexSizeFormatted: formatBytes(buildIndexSize) }
        { name: 'tests',  count: testCount,  storageSize: testStorage,  sizeFormatted: formatBytes(testStorage),  indexSize: testIndexSize,  indexSizeFormatted: formatBytes(testIndexSize)  }
      ]
      total:
        storageSize:        buildStorage + testStorage
        sizeFormatted:      formatBytes(buildStorage + testStorage)
        indexSize:          buildIndexSize + testIndexSize
        indexSizeFormatted: formatBytes(buildIndexSize + testIndexSize)
      raw:
        builds: buildStats
        tests:  testStats
      # additive: how full the database is by data size (not file size), against the retention quota
      usage: computeUsage(buildStats, testStats, systemSetting?.data_retention)
  .catch (e) ->
    next(e)

# Level 1: estimate bytes freed by deleting builds+tests before a date
router.post '/estimate/before-date', (req, res, next) ->
  if (!AccessControl.canAccessReadAny(req.user.role, 'setting'))
    return res.status(403).json({ error: "You don't have permission to perform this action" })

  { untilDate, fromDate } = req.body
  unless untilDate
    return res.status(400).json({ error: 'untilDate is required' })

  cutoff = new Date(untilDate)
  if isNaN(cutoff.getTime())
    return res.status(400).json({ error: 'untilDate is not a valid date' })

  timeQuery = { $lt: cutoff }
  if fromDate
    from = new Date(fromDate)
    if isNaN(from.getTime())
      return res.status(400).json({ error: 'fromDate is not a valid date' })
    timeQuery.$gte = from

  buildQuery = { start_time: timeQuery }
  testQuery  = { start_time: timeQuery }
  db = mongoose.connection.db

  Promise.all([
    Build.countDocuments(buildQuery).exec()
    Test.countDocuments(testQuery).exec()
    db.command({ collStats: 'builds' }).catch -> null
    db.command({ collStats: 'tests'  }).catch -> null
  ]).then ([buildCount, testCount, buildStats, testStats]) ->
    buildPerDoc = perDocDiskBytes(buildStats)
    testPerDoc  = perDocDiskBytes(testStats)
    estimatedBytes = (buildCount * buildPerDoc) + (testCount * testPerDoc)
    res.json
      buildCount:     buildCount
      testCount:      testCount
      estimatedBytes: Math.round(estimatedBytes)
      sizeFormatted:  formatBytes(estimatedBytes)
  .catch (e) -> next(e)

# Strip Steps: estimate the bytes freed by taking the steps out of the tests of builds before a date. Only some tests carry steps
# and they are far bigger than the rest, so the sample must be fair: $sample as the FIRST stage of a pipeline uses a random cursor
# that favours big documents (it said 215 GB for a 36 GB database), so builds are sampled first and the tests are then drawn from
# inside those builds, where $sample is a true random pick. The bytes are data bytes (BSON), the same measure retention uses. Kept
# builds are never touched, so they are left out. The job itself is POST /api/build/purge/strip-steps.
STEP_SAMPLE_BUILDS = 150
STEP_SAMPLE_TESTS = 3000
STEP_SAMPLE_MAX_BUILD_TESTS = 2000
router.post '/estimate/strip-steps', (req, res, next) ->
  if (!AccessControl.canAccessReadAny(req.user.role, 'setting'))
    return res.status(403).json({ error: "You don't have permission to perform this action" })

  unless req.body.untilDate
    return res.status(400).json({ error: 'untilDate is required' })

  untilCutoff = new Date(req.body.untilDate)
  if isNaN(untilCutoff.getTime())
    return res.status(400).json({ error: 'untilDate is not a valid date' })

  estimateStripSteps(untilCutoff, res, next)

estimateStripSteps = (cutoff, res, next) ->
  keptTests = ->
    Build.find({ start_time: { $lt: cutoff }, 'keep.at': { $ne: null } }).select('_id').limit(500).lean().exec().then (kept) ->
      return 0 if kept.length is 0
      Test.countDocuments({ build: { $in: kept.map((b) -> b._id) } }).exec()
  # a fair sample of tests of builds that would be touched: random builds, not too big, then random tests of those builds
  sampleTests = ->
    Build.aggregate([
      { $match: { start_time: { $lt: cutoff }, 'keep.at': null, steps_removed_at: null, tests_removed_at: null } }
      { $sample: { size: STEP_SAMPLE_BUILDS * 5 } }
      { $project: { _id: 1 } }
    ]).exec().then (builds) ->
      ids = builds.map((b) -> b._id)
      return [] if ids.length is 0
      Test.aggregate([{ $match: { build: { $in: ids } } }, { $group: { _id: '$build', n: { $sum: 1 } } }]).exec().then (counts) ->
        usable = counts.filter((c) -> c.n >= 1 and c.n <= STEP_SAMPLE_MAX_BUILD_TESTS).slice(0, STEP_SAMPLE_BUILDS).map((c) -> c._id)
        return [] if usable.length is 0
        Test.aggregate([{ $match: { build: { $in: usable } } }, { $sample: { size: STEP_SAMPLE_TESTS } }]).exec()
  Promise.all([
    Test.countDocuments({ start_time: { $lt: cutoff } }).exec()
    sampleTests()
    keptTests()
  ]).then ([totalCount, docs, keptCount]) ->
    if docs.length is 0
      return res.json { testCount: 0, estimatedBytes: 0, sizeFormatted: '0 B', kept_tests_skipped: keptCount, note: 'No matching tests found' }

    stepBytesOf = (doc) ->
      rest = Object.assign({}, doc)
      delete rest.setup
      delete rest.body
      delete rest.teardown
      Math.max(0, bsonInst.calculateObjectSize(doc) - bsonInst.calculateObjectSize(rest))
    withSteps = docs.filter (doc) -> doc.setup or doc.body or doc.teardown
    if withSteps.length is 0
      return res.json { testCount: 0, estimatedBytes: 0, sizeFormatted: '0 B', kept_tests_skipped: keptCount, note: 'No tests with steps found in the sample' }

    candidates          = Math.max(0, totalCount - keptCount)
    fractionWithSteps   = withSteps.length / docs.length
    stepBytesPerTest    = withSteps.reduce(((sum, doc) -> sum + stepBytesOf(doc)), 0) / docs.length
    estimatedTestCount  = Math.round(candidates * fractionWithSteps)
    estimatedBytes      = candidates * stepBytesPerTest
    res.json
      testCount:          estimatedTestCount
      estimatedBytes:     Math.round(estimatedBytes)
      sizeFormatted:      formatBytes(estimatedBytes)
      kept_tests_skipped: keptCount
      note:               "#{withSteps.length}/#{docs.length} sampled tests have steps (#{Math.round(fractionWithSteps * 100)}%), about #{formatBytes(stepBytesPerTest * docs.length / withSteps.length)} of steps each. An estimate from a random sample of builds and tests: it can be off by up to about half, because a few tests carry most of the steps."
  .catch (e) -> next(e)

# Level 3: estimate bytes freed by deleting all builds under product+type
router.post '/estimate/by-lane', (req, res, next) ->
  if (!AccessControl.canAccessReadAny(req.user.role, 'setting'))
    return res.status(403).json({ error: "You don't have permission to perform this action" })

  { product, type } = req.body
  unless product and type
    return res.status(400).json({ error: 'product and type are required' })

  laneQuery = { product, type }
  db = mongoose.connection.db

  Promise.all([
    Build.find(laneQuery).select('_id').lean().exec()
    db.command({ collStats: 'builds' }).catch -> null
    db.command({ collStats: 'tests'  }).catch -> null
  ]).then ([builds, buildStats, testStats]) ->
    buildCount = builds.length
    if buildCount is 0
      return res.json { buildCount: 0, testCount: 0, estimatedBytes: 0, sizeFormatted: '0 B' }
    buildIds    = builds.map (b) -> b._id
    buildPerDoc = perDocDiskBytes(buildStats)
    testPerDoc  = perDocDiskBytes(testStats)
    countTestsForBuilds(buildIds)
    .then (testCount) ->
      estimatedBytes = (buildCount * buildPerDoc) + (testCount * testPerDoc)
      res.json
        buildCount:     buildCount
        testCount:      testCount
        estimatedBytes: Math.round(estimatedBytes)
        sizeFormatted:  formatBytes(estimatedBytes)
    .catch (e) -> next(e)
  .catch (e) -> next(e)

module.exports = router
