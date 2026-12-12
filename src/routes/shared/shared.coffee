express = require('express')
router = express.Router()
moment = require('moment');
async = require("async")

Build = require('../../models/build')
Test = require('../../models/test')
InvestigatedTest = require('../../models/investigated_test')
TestRelation = require('../../models/test_relation')
Setting = require('../../models/setting')
QuarantinedTest = require('../../models/quarantined_test')
AiAnalysis = require('../../models/ai_analysis')
ObjectId = require('mongoose').Types.ObjectId;
getSystemSetting = require('../../utils/getSystemSetting')
cache = require('../../lib/cache')
{ escapeRegex, safeRegex } = require('../../utils/regex_utils')

TEST_CACHE_TTL = 20 * 24 * 60 * 60
CACHE_PROJECTION = {setup: 0, body: 0, teardown: 0}

SCOPE_FIELDS = ['version', 'team', 'browser', 'device', 'platform', 'platform_version', 'stage']
{ extrasToKey } = require('../../utils/quarantine_evaluator')

applyScopeQuery = (query, buildScope) ->
    SCOPE_FIELDS.forEach (f) ->
        raw = buildScope[f]
        vals = if Array.isArray(raw) then raw.filter((v) -> v) else if raw then [raw] else []
        if vals.length > 0
            query['scope.' + f] = { $in: [''].concat(vals) }
        else
            query['scope.' + f] = ''
    rawKey = buildScope.extras_key
    if Array.isArray(rawKey)
        extraKeys = rawKey.filter((k) -> k)
    else if rawKey
        extraKeys = [rawKey]
    else
        k = extrasToKey(buildScope.extras or {})
        extraKeys = if k then [k] else []
    if extraKeys.length > 0
        query['scope.extras_key'] = { $in: [''].concat(extraKeys) }
    else
        query['scope.extras_key'] = ''

applyStatusFilter = (tests, statusParam) ->
    return tests unless statusParam
    statuses = if Array.isArray(statusParam) then statusParam else [statusParam]
    return tests if statuses.indexOf('All') != -1
    tests.filter (t) -> statuses.indexOf(t.status) != -1

applyExclude = (tests, excludeMap) ->
    fields = Object.keys(excludeMap)
    return tests if fields.length == 0
    tests.map (t) ->
        obj = if t.toObject? then t.toObject() else Object.assign({}, t)
        delete obj[f] for f in fields
        obj

# Return the dashboard resolved by isShareTokenMid
router.get '/dashboard', (req, res, next) ->
  res.json req.sharedDashboard

router.post '/build/filter', (req, res, next) ->
  if(!req.body.product)
    res.status(400)
    return res.json {error: "Product is mandatory"}

  if(!req.body.type)
    res.status(400)
    return res.json {error: "Type is mandatory"}

  isArchive = req.body.is_archive || false
  range = req.body.range || 5

  conditions = [is_archive : isArchive]
  conditions.push({ $or : req.body.product })
  conditions.push({ $or : req.body.type })

  if(req.body.since)
    since = moment(req.body.since).format()
    conditions.push({ start_time: { $gt: since }})

  if(req.body.after)
    after = moment(req.body.after).format()
    conditions.push({ start_time: { $lt: after }})

  if(req.body.version)
    conditions.push({ $or : req.body.version })

  if(req.body.team)
    conditions.push({ $or : req.body.team })

  if(req.body.browser)
    conditions.push({ $or : req.body.browser })

  if(req.body.device)
    conditions.push({ $or : req.body.device })

  if(req.body.platform)
    conditions.push({ $or : req.body.platform })

  if(req.body.platform_version)
    conditions.push({ $or : req.body.platform_version })

  if(req.body.stage)
    conditions.push({ $or : req.body.stage })

  query = {
    $and : conditions
  }

  Build.find(query).
  sort({"start_time": -1}).
  limit(range).
  exec((err, builds) ->
    if(err)
      return next err
    res.json builds
  );

router.post '/build/search', (req, res, next) ->
  if(!req.body.specificQueries)
    if(!req.body.product)
      res.status(400)
      return res.json {error: "Product is mandatory"}

    if(!req.body.type)
      res.status(400)
      return res.json {error: "Type is mandatory"}

  since = 90
  if(req.body.since)
    since = req.body.since

  range = -20
  if(req.body.range)
    range = (-req.body.range)

  query = {}
  regexBoth = /^\^.*\$$/;
  regexStart = /^\^/;
  regexEnd = /\$$/;

  if(req.body.specificQueries)
    # The specific queries carry no is_archive, so without this an archived build still counts as a lane's last run
    query = { $and : [ { is_archive: req.body.is_archive || false }, { $or : req.body.specificQueries } ] }
  else
    productTrim = req.body.product.trim()
    typeTrim = req.body.type.trim()
    if not safeRegex(productTrim) then return res.status(400).json { error: "Invalid regex in product" }
    if not safeRegex(typeTrim) then return res.status(400).json { error: "Invalid regex in type" }
    if(regexBoth.test(productTrim) || regexStart.test(productTrim) || regexEnd.test(productTrim) || /\|/.test(productTrim))
      productQuery = { $regex: productTrim, $options: 'i'}
    else
      productQuery = { $regex: '^'+escapeRegex(productTrim)+'$', $options: 'i'}
    if(regexBoth.test(typeTrim) || regexStart.test(typeTrim) || regexEnd.test(typeTrim) || /\|/.test(typeTrim))
      typeQuery = { $regex: typeTrim, $options: 'i'}
    else
      typeQuery = { $regex: '^'+escapeRegex(typeTrim)+'$', $options: 'i'}

    isArchive = req.body.is_archive || false
    conditions = [
      { is_archive: isArchive },
      { product: productQuery },
      { type: typeQuery },
      { start_time: { $gte: new Date(moment().subtract(since,'day').format()) } },
    ]

    if(req.body.version)
      if not safeRegex(String(req.body.version)) then return res.status(400).json { error: "Invalid regex in version" }
      conditions.push({ version: { $regex: req.body.version, $options: 'i'} })

    if(req.body.team)
      teamTrim = req.body.team.trim()
      if not safeRegex(teamTrim) then return res.status(400).json { error: "Invalid regex in team" }
      if(regexBoth.test(teamTrim) || regexStart.test(teamTrim) || regexEnd.test(teamTrim) || /\|/.test(teamTrim))
        conditions.push({ team: { $regex: teamTrim, $options: 'i'} })
      else
        conditions.push({ team: { $regex: '^'+escapeRegex(teamTrim)+'$', $options: 'i'} })

    if(req.body.browser)
      if not safeRegex(String(req.body.browser)) then return res.status(400).json { error: "Invalid regex in browser" }
      conditions.push({ browser: { $regex: req.body.browser, $options: 'i'} })

    if(req.body.device)
      if not safeRegex(String(req.body.device)) then return res.status(400).json { error: "Invalid regex in device" }
      conditions.push({ device: { $regex: req.body.device, $options: 'i'} })

    if(req.body.platform)
      platformTrim = req.body.platform.trim()
      if not safeRegex(platformTrim) then return res.status(400).json { error: "Invalid regex in platform" }
      if(regexBoth.test(platformTrim) || regexStart.test(platformTrim) || regexEnd.test(platformTrim) || /\|/.test(platformTrim))
        conditions.push({ platform: { $regex: platformTrim, $options: 'i'} })
      else
        conditions.push({ platform: { $regex: '^'+escapeRegex(platformTrim)+'$', $options: 'i'} })

    if(req.body.platform_version)
      if not safeRegex(String(req.body.platform_version)) then return res.status(400).json { error: "Invalid regex in platform_version" }
      conditions.push({ platform_version: { $regex: req.body.platform_version, $options: 'i'} })

    if(req.body.stage)
      stageTrim = req.body.stage.trim()
      if not safeRegex(stageTrim) then return res.status(400).json { error: "Invalid regex in stage" }
      if(regexBoth.test(stageTrim) || regexStart.test(stageTrim) || regexEnd.test(stageTrim) || /\|/.test(stageTrim))
        conditions.push({ stage: { $regex: stageTrim, $options: 'i'} })
      else
        conditions.push({ stage: { $regex: '^'+escapeRegex(stageTrim)+'$', $options: 'i'} })

    query = { $and : conditions }

  Build.aggregate()
  .sort({start_time:1})
  .match(query)
  .group(
    {
      _id:  {
        product:  "$product",
        type: "$type",
        version: "$version",
        team: "$team",
        browser: "$browser",
        device: "$device",
        platform: "$platform",
        platform_version: "$platform_version",
        stage: "$stage"
      },
      product: { $last: "$product"},
      type: { $last: "$type"},
      version: { $last: "$version"},
      team: { $last: "$team"},
      browser: { $last: "$browser"},
      device: { $last: "$device"},
      platform: { $last: "$platform"},
      platform_version: { $last: "$platform_version"},
      stage: { $last: "$stage"},
      build: { $last: "$build"},
      start_time: { $last: "$start_time"},
      end_time: { $last: "$end_time"},
      environments: {$last: "$environments"},
      settings: {$last: "$settings"},
      aggregate_last_id: {
        $last : "$_id"
      },
      aggregate_last_start_time: {
        $last: "$start_time"
      },
      status: {
        $last: "$status"
      },
      aggregate_previous_runs: {
        $push: {
          _id: "$_id",
          build: "$build",
          start_time: "$start_time",
          status: "$status"
        }
      }
  })
  .project(
    {
      _id: "$_id",
      product: "$product",
      type: "$type",
      version: "$version",
      browser: "$browser",
      device: "$device",
      team: "$team",
      platform: "$platform",
      platform_version: "$platform_version",
      stage: "$stage",
      build: "$build",
      start_time: "$start_time",
      end_time: "$end_time",
      aggregate_last_id: "$aggregate_last_id",
      aggregate_last_start_time: "$aggregate_last_start_time",
      status: "$status",
      aggregate_previous_runs: {
        $slice : ["$aggregate_previous_runs", range]
      },
      environments: "$environments",
      settings: "$settings"
  })
  .exec((err, builds) -> res.json builds );

router.get '/build/entity/producttype', (req, res, next) ->
  entities = ['product','type']
  async.map(entities,
    (item, callback) ->
        Build.distinct(item).
        exec((err, entity) ->
            _t = {}
            _t[item] = entity
            callback(err,_t)
        )
    (err,rs) ->
        if err
          return next(err)
        res.json rs
  )

router.post '/test/filter', (req, res, next) ->
    if(!req.body.build)
        res.status(400)
        return res.json {error: "Build id is mandatory"}

    if( typeof req.body.build == 'string' )
        query = {
          build: new ObjectId(req.body.build)
        }
    else
        ins = []
        Test.buildBuildsQuery(ins,req.body.build)
        query = {
            build : {
                $in : ins
            }
        }
    conditions = []
    if(req.body.status)
        status = []
        Test.buildStatusQuery(status,req.body.status)
        conditions.push({ $or: status })

    if(conditions.length>0)
        query.$and = conditions

    if(req.body.exclude)
        exclude = {}
        Test.buildExcludeFieldQuery(exclude,req.body.exclude)

    Test.find(query,exclude)
    .sort({uid:1})
    .exec((err, tests) ->
        if(err)
            return next err
        res.json tests
    );

router.post '/test/aggregate/stable', (req, res, next) ->
    if(req.body.builds)
        Test.aggregate()
        .match({ $and : [
            { build : {$in : req.body.builds.map((el) -> ObjectId(el) )} },
            { $or: [ { is_rerun: false }, { is_rerun: null} ]}
            ]
        })
        .group({ _id: "$uid", total: { $sum: 1 }, status: { $push: "$status" }, trace: { $push: { $substr: ["$status", 0, 1] } } })
        .project({
            total : "$total",
            trace : "$trace",
            fails: {
                $filter: {
                    input: '$status',
                    as: 's',
                    cond: { $eq: ['$$s', 'FAIL'] }
                }
            },
            passes: {
                $filter: {
                    input: '$status',
                    as: 's',
                    cond: { $eq: ['$$s', 'PASS'] }
                }
            },
            skips: {
                $filter: {
                    input: '$status',
                    as: 's',
                    cond: { $eq: ['$$s', 'SKIP'] }
                }
            }
        })
        .project({
            failNumber : { $size: "$fails" },
            passNumber : { $size: "$passes" },
            skipNumber : { $size: "$skips" },
            total: "$total",
            size : { $size:  "$trace" }
        })
        .project({
            percentage_f: { $divide: [ "$failNumber", "$total" ] },
            percentage_p: { $divide: [ "$passNumber", "$total" ] },
            percentage_s: { $divide: [ "$skipNumber", "$total" ] },
            size : "$size"
        })
        .match({
            $or : [
                { percentage_f : { $eq : 1.0 } },
                { percentage_p : { $eq : 1.0 } },
                { percentage_s : { $eq : 1.0 } }
            ]
        })
        .exec((err, tests) -> res.json tests );
    else
        res.status(404)
        res.json {"error": "builds list is mandatory"}

router.post '/test/aggregate/unstable', (req, res, next) ->
    if(req.body.builds)
        Test.aggregate()
        .match({
            $and : [
                { build : {$in : req.body.builds.map((el) -> ObjectId(el) )} },
                { $or: [ { is_rerun: false }, { is_rerun: null} ]} ]
        })
        .group({
            _id: "$uid",
            total: { $sum: 1 },
            status: { $push: "$status" },
            trace: { $push: { $substr: ["$status", 0, 1] } }
        })
        .project({
            total : "$total" ,
            trace : "$trace",
            fails: {
                $filter: {
                    input: '$status',
                    as: 's',
                    cond: {
                        $or: [
                            {$eq: ['$$s', "FAIL"]},
                            {$eq: ['$$s', "SKIP"]}
                        ]
                    }
                }
            }
        })
        .project({
            failNumber : { $size: "$fails" },
            total: "$total" ,
            trace : "$trace"
        })
        .project({
            percentage: { $divide: [ "$failNumber", "$total" ] },
            trace : "$trace"
        })
        .match({
            $and: [
                { percentage : { $lt : 0.9 }},
                { percentage : { $gt : 0.0 }}
            ]
        })
        .sort({ percentage: -1 })
        .exec((err, tests) -> res.json tests );
    else
        res.status(404)
        res.json {"error": "builds list is mandatory"}

router.post '/test/aggregate/trend', (req, res, next) ->
    if(req.body.builds)
        Test.aggregate()
        .match({
            $and : [
                { build : {$in : req.body.builds.map((el) -> ObjectId(el) )} }
                ]
        })
        .group({
            _id: "$uid",
            trend: { $push: {
                    build: "$build",
                    status : "$status",
                    start_time: "$start_time",
                    uid : "$uid",
                    id: "$_id",
                    failure: "$failure",
                    is_rerun: "$is_rerun"
                }
            }
        })
        .project({
            trend : "$trend"
        })
        .exec((err, tests) -> res.json tests );
    else
        res.status(404)
        res.json {"error": "builds list is mandatory"}

router.post '/investigated_test/filter', (req, res, next) ->
    if(!req.body.product)
        res.status(400)
        return res.json {error: "Product is mandatory"}

    if(!req.body.type)
        res.status(400)
        return res.json {error: "Type is mandatory"}

    getSystemSetting(req, "SYSTEM_SETTING", false, (setting) ->
        sinceDay = 30

        if(setting && setting.analysisSinceDay)
            sinceDay = setting.analysisSinceDay

        if(req.body.fromDate)
            fromDate = req.body.fromDate
        else
            fromDate = moment().subtract(sinceDay,'day').format()

        if(req.body.exclude)
            exclude = {}
            InvestigatedTest.buildExcludeFieldQuery(exclude,req.body.exclude)

        if(req.body.activeRegEx)
            safeProduct = safeRegex(req.body.product)
            safeType = safeRegex(req.body.type)
            if not safeProduct or not safeType
                return res.status(400).json {error: "Invalid regex pattern"}
            query = { $and : [
                { product: { $regex: safeProduct, $options: 'i'} },
                { type: { $regex: safeType, $options: 'i'} },
                { create_at: { $gte: new Date(moment().subtract(sinceDay,'day').format()) } }
            ]}
        else
            query = {
                product: req.body.product
                type: req.body.type
                create_at: { $gte: fromDate }
            }
        InvestigatedTest.find(query,exclude)
        .exec((err, invTests) ->
            if err
                return next(err)
            else
                res.json invTests
        )
    )

router.post '/test_relation/filter', (req, res, next) ->
    if(!req.body.product)
        res.status(400)
        return res.json {error: "Product is mandatory"}

    if(!req.body.type)
        res.status(400)
        return res.json {error: "Type is mandatory"}

    if(req.body.activeRegEx)
        safeProduct = safeRegex(req.body.product)
        safeType = safeRegex(req.body.type)
        if not safeProduct or not safeType
            return res.status(400).json {error: "Invalid regex pattern"}
        query = { $and : [
            { product: { $regex: safeProduct, $options: 'i'} },
            { type: { $regex: safeType, $options: 'i'} }
        ]}
    else
        query = {
            product: req.body.product
            type: req.body.type
        }

    if(req.body.exclude)
        exclude = {}
        TestRelation.buildExcludeFieldQuery(exclude,req.body.exclude)

    TestRelation.find(query,exclude).
    exec((err, tests) ->
        if(err)
          return next err
        res.json tests
    );

router.post '/build/entity/recommend', (req, res, next) ->
  if(!req.body.product)
    res.status(400)
    return res.json {error: "Product is mandatory"}

  if(!req.body.type)
    res.status(400)
    return res.json {error: "Type is mandatory"}

  since = req.body.since || 300
  query = {
    product: req.body.product,
    type: req.body.type,
    start_time: { $gte: new Date(moment().subtract(since,'day').format()) }
  }

  if(req.body.version)
    if not safeRegex(String(req.body.version)) then return res.status(400).json {error: "Invalid regex in version"}
    query.version = { $regex: req.body.version, $options: 'i'}

  if(req.body.team)
    if not safeRegex(String(req.body.team)) then return res.status(400).json {error: "Invalid regex in team"}
    query.team = { $regex: req.body.team, $options: 'i'}

  if(req.body.browser)
    if not safeRegex(String(req.body.browser)) then return res.status(400).json {error: "Invalid regex in browser"}
    query.browser = { $regex: req.body.browser, $options: 'i'}

  if(req.body.device)
    if not safeRegex(String(req.body.device)) then return res.status(400).json {error: "Invalid regex in device"}
    query.device = { $regex: req.body.device, $options: 'i'}

  if(req.body.platform)
    if not safeRegex(String(req.body.platform)) then return res.status(400).json {error: "Invalid regex in platform"}
    query.platform = { $regex: req.body.platform, $options: 'i'}

  if(req.body.platform_version)
    if not safeRegex(String(req.body.platform_version)) then return res.status(400).json {error: "Invalid regex in platform_version"}
    query.platform_version = { $regex: req.body.platform_version, $options: 'i'}

  if(req.body.stage)
    if not safeRegex(String(req.body.stage)) then return res.status(400).json {error: "Invalid regex in stage"}
    query.stage = { $regex: req.body.stage, $options: 'i'}

  if(req.body.extras)
    for k, v of req.body.extras
      query["extras.#{k}"] = v

  extrasNormRec = { $cond: { if: { $gt: [{ $size: { $ifNull: [{ $objectToArray: '$extras' }, []] } }, 0] }, then: '$extras', else: null } }

  Build.aggregate()
  .match(query)
  .group({
    _id: {
      $concat: ['$product', '_', '$type']
    },
    recommends: {
      $addToSet: {
        product: '$product',
        type: '$type',
        team: '$team',
        version: '$version',
        browser: '$browser',
        device: '$device',
        platform: '$platform',
        platform_version: '$platform_version',
        stage: '$stage',
        extras: extrasNormRec
      }
    }
  })
  .exec((err, recommends) ->
    if(recommends[0] != undefined)
      rs = recommends[0]
      if(rs.recommends != undefined)
        rs.total = rs.recommends.length
    else
      rs = recommends
    res.json rs
  )

router.post '/setting/filter', (req, res, next) ->
  if(!req.body.product)
    res.status(400)
    return res.json {error: "Product is mandatory"}

  if(!req.body.type)
    res.status(400)
    return res.json {error: "Type is mandatory"}
  conditions = []
  conditions.push({ product : req.body.product })
  conditions.push({ type : req.body.type })
  query = {
      $and : conditions
  }
  Setting.find(query).
  limit(1).
  exec((err, cases) ->
    if(err)
      return next(err)
    res.json cases
  );

router.post '/test/filter/all', (req, res, next) ->
  if(!req.body.build)
    res.status(400)
    return res.json {error: "Build id is mandatory"}

  buildIds = if typeof req.body.build == 'string' then [req.body.build] else req.body.build

  async.map buildIds, ((buildId, cb) -> cache.get "test:v2:#{buildId}", cb), (err, cacheResults) ->
    cachedResults = []
    uncachedBuildIds = []

    for i in [0...buildIds.length]
      buildId = buildIds[i]
      cached = cacheResults[i]
      if cached != undefined && cached != null && cached.length > 0
        cachedResults = cachedResults.concat(cached)
      else
        uncachedBuildIds.push(buildId)

    respond = (tests) ->
      result = applyStatusFilter(tests, req.body.status)
      if req.body.exclude
        excl = {}
        Test.buildExcludeFieldQuery(excl, req.body.exclude)
        result = applyExclude(result, excl)
      res.json result

    if uncachedBuildIds.length == 0
      return respond(cachedResults)

    ins = []
    Test.buildBuildsQuery(ins, uncachedBuildIds)
    query = { build: { $in: ins } }

    Test.find(query, CACHE_PROJECTION)
    .sort({uid:1})
    .exec((err, tests) ->
      if(err)
        return next(err)

      testsByBuild = {}
      for test in tests
        buildId = test.build.toString()
        testsByBuild[buildId] ?= []
        testsByBuild[buildId].push(test)

      # Use short TTL for in-progress builds to limit stale partial data.
      # Completed builds (end_time set) get full TTL. In-progress or unknown get 2 min.
      buildIdsToCheck = Object.keys(testsByBuild)
      completedQuery = Build.find({ _id: { $in: buildIdsToCheck }, end_time: { $exists: true, $ne: null } }, { _id: 1 })
      completedQuery.exec (buildErr, completedBuilds) ->
        completedSet = {}
        if not buildErr and completedBuilds
          for b in completedBuilds
            completedSet[b._id.toString()] = true
        for buildId, buildTests of testsByBuild
          ttl = if completedSet[buildId] then TEST_CACHE_TTL else 120
          cache.set "test:v2:#{buildId}", buildTests, ttl

      respond(cachedResults.concat(tests))
    )

router.post '/quarantine/filter', (req, res, next) ->
  query = {}
  if req.body.product
    query.product = req.body.product
  if req.body.type
    query.type = req.body.type
  if req.body.is_active != undefined
    query.is_active = req.body.is_active
  if req.body.scope
    applyScopeQuery(query, req.body.scope)

  QuarantinedTest.find(query).exec (err, docs) ->
    if err
      return next err
    res.json docs

router.get '/ai/analyses', (req, res, next) ->
  { product, type } = req.query
  if not product or not type
    return res.status(400).json({ error: 'product and type required' })
  AiAnalysis.find({ product: product, type: type })
  .select('test_id result provider model created_at')
  .sort({ created_at: -1 })
  .exec((err, records) ->
    if err then return next(err)
    res.json(records)
  )

module.exports = router
