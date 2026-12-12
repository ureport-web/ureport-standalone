express = require('express')
router = express.Router()
moment = require('moment');

Build = require('../models/build')
Test = require('../models/test')
ObjectId = require('mongoose').Types.ObjectId;
ISODate = require('mongoose').Types.ISODate;
async = require("async")

registerAudit = require('../utils/register_audit')
AccessControl = require('../utils/ac_grants')
{ getLicenseState } = require('../utils/license')
{ escapeRegex, safeRegex } = require('../utils/regex_utils')
buildService = require('../utils/build_service')
{ parseJunit } = require('../utils/junit_parser')
multer = require('multer')
{ requireRole } = require('../utils/route_guards')
{ matchForLanes } = require('../utils/latest_status_query')
cache = require('../lib/cache')
component = 'build'

Setting = require('../models/setting')
TestRelation = require('../models/test_relation')
User = require('../models/user')
logger = require('../utils/logger')
QuarantinedTest = require('../models/quarantined_test')
PurgeJob = require('../models/purge_job')
Audit = require('../models/audit')
{ createPurgeRunner, toView, stableKey } = require('../utils/purge_runner')

# NOTE: Lane quota is enforced on the frontend only (applyLaneQuota in license.service.ts).
# Backend intentionally returns the full unfiltered list — lanes are derived aggregations,
# not stored objects, so server-side slicing would be fragile and order-sensitive.
# Risk: API scraping exposes lane names beyond quota. Accepted trade-off.
router.get '/active-lanes', (req, res, next) ->
  days = parseInt(req.query.days) || 7
  sinceDate = new Date(Date.now() - days * 24 * 60 * 60 * 1000)
  extrasNorm = { $cond: { if: { $gt: [{ $size: { $ifNull: [{ $objectToArray: '$extras' }, []] } }, 0] }, then: '$extras', else: null } }
  Build.aggregate([
    { $match: { start_time: { $gte: sinceDate }, is_archive: false } },
    { $group: {
      _id: {
        product: '$product', type: '$type', team: '$team',
        browser: '$browser', device: '$device', platform: '$platform',
        platform_version: '$platform_version', stage: '$stage', extras: extrasNorm
      }
    }},
    { $project: {
      _id: 0,
      product: '$_id.product', type: '$_id.type', team: '$_id.team',
      browser: '$_id.browser', device: '$_id.device', platform: '$_id.platform',
      platform_version: '$_id.platform_version', stage: '$_id.stage', extras: '$_id.extras'
    }}
  ]).exec (err, lanes) ->
    if err then return next(err)
    res.json lanes

router.get '/:id',  (req, res, next) ->
  Build.findOne({_id: req.params.id}).
  exec((err, build) ->
    if(err)
      return next err

    if(build)
      res.json build
    else
      res.status(404)
      res.json {"error": "Cannot find Build with id " + req.params.id}
  );

router.post '/',  (req, res, next) ->
  if (!AccessControl.canAccessCreateAny(req.user.role,component))
    return res.status(403).json({"error": "You don't have permission to perform this action"})

  if(!req.body.product)
    res.status(400)
    return res.json {error: "Product is mandatory"}

  if(!req.body.type)
    res.status(400)
    return res.json {error: "Type is mandatory"}
  
  if(!req.body.build)
    res.status(400)
    return res.json {error: "Build is mandatory"}

  buildService.findOrCreateBuild(req.body, (err, rs) ->
    if(err)
      return next err
    res.json rs
  )

# JUnit XML import: one or more files in, one build out. The build fields travel in the form.
# Files stay in memory (nothing is written to disk) and are parsed one request at a time.
IMPORT_MAX_FILE = 20 * 1024 * 1024
IMPORT_MAX_FILES = 1000
IMPORT_MAX_TOTAL = 100 * 1024 * 1024
IMPORT_BATCH = 100
importUpload = multer({ storage: multer.memoryStorage(), limits: { fileSize: IMPORT_MAX_FILE, files: IMPORT_MAX_FILES } }).array('file', IMPORT_MAX_FILES)

# Checked before the upload is read, so a caller without permission cannot make the server buffer files.
importPermission = (req, res, next) ->
  if (!AccessControl.canAccessCreateAny(req.user.role, component))
    return res.status(403).json({"error": "You don't have permission to perform this action"})
  next()

importBody = (req, res, next) ->
  length = parseInt(req.headers['content-length'])
  if length > IMPORT_MAX_TOTAL
    return res.status(413).json({ error: 'upload larger than the import limit' })
  importUpload req, res, (err) ->
    if err
      if err.code == 'LIMIT_FILE_SIZE'
        return res.status(413).json({ error: 'file larger than the import limit' })
      if err.code == 'LIMIT_FILE_COUNT' or err.code == 'LIMIT_UNEXPECTED_FILE'
        return res.status(413).json({ error: 'too many files in one import' })
      return res.status(400).json({ error: err.message })
    total = (req.files or []).reduce(((sum, f) -> sum + f.size), 0)
    if total > IMPORT_MAX_TOTAL
      return res.status(413).json({ error: 'upload larger than the import limit' })
    next()

importLaneFields = ['version', 'team', 'browser', 'device', 'platform', 'platform_version', 'stage']

router.post '/import/junit', importPermission, importBody, (req, res, next) ->
  body = req.body

  if(!body.product)
    return res.status(400).json {error: "Product is mandatory"}
  if(!body.type)
    return res.status(400).json {error: "Type is mandatory"}
  if(!body.build)
    return res.status(400).json {error: "Build is mandatory"}

  closeAfter = not (body.close == 'false' or body.close == '0' or body.close == false)
  if closeAfter and (!AccessControl.canAccessUpdateAny(req.user.role, component))
    return res.status(403).json({"error": "You don't have permission to perform this action"})

  files = req.files or []
  if files.length == 0
    return res.status(400).json {error: 'Please provide at least one JUnit XML file in the "file" field.'}

  extras = undefined
  if body.extras
    try
      extras = JSON.parse(body.extras)
    catch e
      return res.status(400).json {error: 'extras must be a JSON object'}
    if not extras or typeof extras isnt 'object' or Array.isArray(extras)
      return res.status(400).json {error: 'extras must be a JSON object'}

  parsed = parseJunit(files.map((f) -> f.buffer.toString('utf8')), { uidTemplate: body.uid_template or undefined })
  if parsed.error
    return res.status(400).json {error: parsed.error}
  if parsed.tests.length == 0
    return res.status(400).json {error: 'No test cases found in the file(s).'}

  lane = { product: body.product, type: body.type, build: body.build }
  importLaneFields.forEach (f) -> lane[f] = body[f] if body[f]
  lane.extras = extras if extras

  buildService.findOrCreateBuild lane, (err, build) ->
    return next err if err

    parsed.tests.forEach (t) -> t.build = build._id
    chunks = []
    i = 0
    while i < parsed.tests.length
      chunks.push parsed.tests.slice(i, i + IMPORT_BATCH)
      i += IMPORT_BATCH

    saved = 0
    async.eachSeries chunks, ((chunk, done) ->
      Test.insertMany chunk, { ordered: true }, (err, docs) ->
        saved += docs.length if docs
        done err
    ), (err) ->
      return next err if err
      cache.del "test:v2:#{build._id}"

      respond = (status) ->
        out = {
          build: { _id: build._id, product: build.product, type: build.type, build: build.build }
          files: files.length
          tests: { saved: saved, skipped_invalid: parsed.invalid }
          duplicate_uids: parsed.duplicate_uids
        }
        importLaneFields.forEach (f) -> out.build[f] = build[f] if build[f]
        out.status = status if status
        res.json out

      registerAudit(req, res, 'BUILD_IMPORT', 'Import JUnit XML', 'build', { product: body.product, type: body.type })
      return respond(null) unless closeAfter
      buildService.closeBuild String(build._id), {}, (err, result) ->
        return next err if err
        respond(if result.code == 'OK' then result.status else null)

# update build
router.put '/:id',  (req, res, next) ->
  if (!AccessControl.canAccessUpdateAny(req.user.role,component))
      return res.status(403).json({"error": "You don't have permission to perform this action"})
  Build.findOne({_id: req.params.id}).
  exec((err, build) ->
    if err
      return next err

    if build
      #perform update
      Build.updateAttributes(build, req.body)
      build.save (err, results) ->
        if err
          return next err

        res.json build
    else
      res.status(404)
      res.json {"error": "Cannot find Build with id " + req.params.id}
  );

router.delete '/:id',  (req, res, next) ->
  if (!AccessControl.canAccessDeleteAny(req.user.role,component))
      return res.status(403).json({"error": "You don't have permission to perform this action"})

  Build.findOne({ _id: req.params.id, 'keep.at': { $ne: null } }).select('_id').lean().exec (keptErr, kept) ->
    return next keptErr if keptErr
    return res.status(409).json({ error: 'This build is kept. Release it first.' }) if kept
    registerAudit(req, res, 'BUILD_DELETE', 'Delete Build', 'build', { uid: req.params.id, product: 'UNKNOWN', type: 'UNKNOWN' })
    Build.deleteOne({_id: req.params.id}).
    exec((err, build) ->
      if err
        return next err

      Test.deleteMany({build: req.params.id}).
        exec((err, rs) ->
          if err
            return next err
          res.json rs
      );
  );

router.put '/status/:id',  (req, res, next) ->
  if (!AccessControl.canAccessUpdateAny(req.user.role,component))
      return res.status(403).json({"error": "You don't have permission to perform this action"})
  Build.findOne({_id: req.params.id}).
  exec((err, build) ->
    if err
      return next err
    if build
      #perform update
      Build.updateStatus(build, req.body)
      build.save (err, results) ->
        if err
          return next err
        res.json build
    else
      res.status(404)
      res.json {"error": "Cannot find Build with id " + req.params.id}
  );

router.post '/status/calculate/:id',  (req, res, next) ->
  if (!AccessControl.canAccessUpdateAny(req.user.role,component))
    return res.status(403).json({"error": "You don't have permission to perform this action"})

  buildService.closeBuild(req.params.id, { update: req.body.is_update_build_status }, (err, result) ->
    if err
      return next err

    if result.code == 'NO_TESTS'
      res.status(404)
      return res.json {message: "Cannot find any tests with build id " + req.params.id}
    if result.code == 'NO_BUILD'
      res.status(404)
      return res.json {message: "Cannot find build id " + req.params.id}

    res.json { status: result.status, end_time: result.end_time }
  )

router.post '/status/latest',  (req, res, next) ->
  if (!AccessControl.canAccessReadAny(req.user.role,component))
    return res.status(403).json({"error": "You don't have permission to perform this action "+ component})

  query = req.body.query
  since = req.body.since

  if !query or !Array.isArray(query) or query.length is 0
    return res.status(400).json { message: 'query must be a non-empty array' }

  matchQuery = matchForLanes(query)
  if since
    matchQuery.start_time = { '$gte': new Date(since) }

  normalizedExtras = {
    $cond: {
      if: { $gt: [{ $size: { $ifNull: [{ $objectToArray: "$extras" }, []] } }, 0] },
      then: "$extras",
      else: null
    }
  }

  # Sorted in the (product, type, start_time desc) index order so the newest build of each lane comes first
  Build.aggregate()
  .match(matchQuery)
  .sort({ product: 1, type: 1, start_time: -1 })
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
        stage: "$stage",
        extras: normalizedExtras
      },
      product: { $first: "$product"},
      type: { $first: "$type"},
      build: { $first: "$build"},
      status: { $first: "$status"},
      start_time: { $first: "$start_time"}
  })
  .exec((err, cols) ->
    if err
      return next err

    if(cols != undefined && cols.length > 0)
      res.json cols
    else
      res.status(404)
      res.json { message: 'Cannot find' }
  );
  # res.json req.body

router.post '/comment/:id', requireRole('admin', 'operator'), (req, res, next) ->
  Build.findOne({_id: req.params.id}).
  exec((err, build) ->
    if err
      return next(err)

    if build
      Build.addComment(build, req.body)
      build.save (err, results) ->
        if err
          return next(err)
        res.json build
    else
      res.status(404)
      res.json {"error": "Cannot find Build with id " + req.params.id}
  );

router.put '/comment/:id', requireRole('admin', 'operator'), (req, res, next) ->
  Build.findOne({_id: req.params.id}).
  exec((err, build) ->
    if err
      return next(err)

    if build
      Build.updateComments(build, req.body)
      build.save (err, rs) ->
        if err
          return next(err)
        res.json rs
    else
      res.status(404)
      res.json {"error": "Cannot find build with id " + req.params.id}
  );

router.post '/outage/comment/:buildId',  (req, res, next) ->
  if(!req.body.search_type)
    res.status(400)
    return res.json {error: "search_type is mandatory"}

  if(!req.body.pattern)
    res.status(400)
    return res.json {error: "pattern is mandatory"}

  if(!req.body.comment)
    res.status(400)
    return res.json {error: "comment is mandatory"}
  
  Build.findOne({_id: req.params.buildId}).
  exec((err, build) ->
    if err
      return next(err)

    if build
      Build.addOutageComment(build, req.body)
      Build.findOneAndUpdate({ _id: new ObjectId(req.params.buildId) }, build,
          {
              upsert: true,
              new: true,
              runValidators: true
          },
          (err, rs) ->
              if err
                  return next(err)
              res.json rs
      )
      # build.save (err, results) ->
      #   if err
      #     return next(err)
      #   res.json build
    else
      res.status(404)
      res.json {"error": "Cannot find Build with id " + req.params.id}
  );

# add/update outage based on buildID
router.post '/outage/:buildId',  (req, res, next) ->
  if (!AccessControl.canAccessUpdateAny(req.user.role,'outage'))
    return res.status(403).json({"error": "You don't have permission to perform this action"})

  Build.findOne({_id: req.params.buildId}).
  exec((err, build) ->
    if err
      return next(err)

    if build
      Build.manipulateOutage(build, req.body)
      Build.findOneAndUpdate({ _id: new ObjectId(req.params.buildId) }, build,
          {
              upsert: true,
              new: true,
              runValidators: true
          },
          (err, rs) ->
              if err
                  return next(err)
              res.json rs
      )
    else
      res.status(404)
      res.json {"error": "Cannot find Build with id " + req.params.buildId}
  );

router.post '/filter',  (req, res, next) ->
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

  # since = moment("2010-01-01").format()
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

  if(req.body.extras)
    for k, v of req.body.extras
      cond = {}
      cond["extras.#{k}"] = v
      conditions.push(cond)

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

router.get '/entity/read',  (req, res, next) ->
  entities = ['product', 'type', 'version','device','team', 'browser']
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

# NOTE: Lane quota is enforced on the frontend only (applyLaneQuota in license.service.ts).
# Backend intentionally returns the full unfiltered list — lanes are derived aggregations,
# not stored objects, so server-side slicing would be fragile and order-sensitive.
# Risk: API scraping exposes lane names beyond quota. Accepted trade-off.
router.get '/entity/producttype',  (req, res, next) ->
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

# NOTE: Lane quota is enforced on the frontend only (applyLaneQuota in license.service.ts).
# Backend intentionally returns the full unfiltered list — lanes are derived aggregations,
# not stored objects, so server-side slicing would be fragile and order-sensitive.
# Risk: API scraping exposes lane names beyond quota. Accepted trade-off.
router.post '/entity/recommend',  (req, res, next) ->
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
  );

router.post '/entity/others',  (req, res, next) ->
  if(!req.body.product)
    res.status(400)
    return res.json {error: "Product is mandatory"}

  if(!req.body.type)
    res.status(400)
    return res.json {error: "Type is mandatory"}

  filterFields = ['team','version','device','browser','platform','platform_version','stage']
  isFiltered = filterFields.some (f) -> !!req.body[f]
  cacheKey = "entity:others:#{req.body.product}:#{req.body.type}"
  condition = { product : req.body.product, type: req.body.type}

  if(req.body.team)
    condition['team'] = req.body.team
  if(req.body.version)
    condition['version'] = req.body.version
  if(req.body.device)
    condition['device'] = req.body.device
  if(req.body.browser)
    condition['browser'] = req.body.browser
  if(req.body.platform)
    condition['platform'] = req.body.platform
  if(req.body.platform_version)
    condition['platform_version'] = req.body.platform_version
  if(req.body.stage)
    condition['stage'] = req.body.stage

  cache.get cacheKey, (cacheErr, cached) ->
    if cached and not isFiltered
      return res.json cached

    entities = ['version','device','team', 'browser', 'platform', 'platform_version', 'stage']
    async.map(entities,
      (item, callback) ->
        Build.distinct(item, condition).
        exec((err, entity) ->
          _t = {}
          _t[item] = entity
          callback(err,_t)
        )
      (err, rs) ->
        if err
          return next(err)

        Build.aggregate([
          { $match: condition },
          { $project: { extras: { $objectToArray: { $ifNull: ['$extras', {}] } } } },
          { $unwind: '$extras' },
          { $group: { _id: '$extras.k', values: { $addToSet: '$extras.v' } } }
        ]).exec (extrasErr, extrasResult) ->
          if extrasErr
            return next(extrasErr)

          extrasMap = {}
          if extrasResult
            extrasResult.forEach (item) -> extrasMap[item._id] = item.values

          rs.push({ extras: extrasMap })
          if not isFiltered
            cache.set cacheKey, rs, 600
          res.json rs
    )

router.post '/total',  (req, res, next) ->
    query = {}
    if(req.body.product)
      query.product = req.body.product

    if(req.body.type)
      query.type = req.body.type

    if(req.body.version)
      query.version = req.body.version

    if(req.body.team)
      query.team = req.body.team

    if(req.body.browser)
      query.browser = req.body.browser

    if(req.body.device)
      query.device = req.body.device
    
    if(req.body.platform)
      query.platform = req.body.platform

    if(req.body.platform_version)
      query.platform_version = req.body.platform_version

    if(req.body.stage)
      query.stage = req.body.stage

    if(req.body.extras)
      for k, v of req.body.extras
        query["extras.#{k}"] = v

    if(req.body.untilDate)
      untilDate = moment(req.body.untilDate).format()
      query.start_time = {
        '$lt': new Date(untilDate)
      }

    # same filter as the list: only kept builds
    if(req.body.keptOnly is true)
      query['keep.at'] = { '$ne': null }

    Build.find(query)
    .count()
    .exec((err, count) ->
      if err
        return next(err)
      res.json count
    );

# Keep a build: it and its tests are never deleted by data retention or a purge, whatever its age.
MAX_KEEP_BULK = 1000
cleanNote = (note) -> if typeof note is 'string' then note.trim().slice(0, 500) else ''

router.put '/:id/keep', requireRole('admin', 'operator'), (req, res, next) ->
  return res.status(404).json({ error: 'Cannot find Build with id ' + req.params.id }) unless /^[0-9a-fA-F]{24}$/.test(req.params.id)
  return res.status(400).json({ error: 'keep must be true or false' }) unless typeof req.body.keep is 'boolean'
  update = if req.body.keep
    { $set: { keep: { by: req.user._id, by_name: req.user.username, at: new Date(), note: cleanNote(req.body.note) } } }
  else
    { $unset: { keep: '' } }
  Build.findOneAndUpdate({ _id: req.params.id }, update, { new: true }).select('product type keep').lean().exec (err, build) ->
    return next err if err
    return res.status(404).json({ error: 'Cannot find Build with id ' + req.params.id }) unless build
    registerAudit(req, res, (if req.body.keep then 'BUILD_KEEP' else 'BUILD_RELEASE'), (if req.body.keep then 'Keep build' else 'Release kept build'), 'build', { uid: req.params.id, product: build.product or 'UNKNOWN', type: build.type or 'UNKNOWN' })
    res.json { id: String(build._id), keep: build.keep or null }

# Keep or release several builds at once (the builds table).
router.post '/keep', requireRole('admin', 'operator'), (req, res, next) ->
  ids = req.body.builds
  if not Array.isArray(ids) or ids.length is 0 or ids.length > MAX_KEEP_BULK or not ids.every(isObjectIdString)
    return res.status(400).json({ error: "builds must be a list of 1 to #{MAX_KEEP_BULK} build ids" })
  return res.status(400).json({ error: 'keep must be true or false' }) unless typeof req.body.keep is 'boolean'
  update = if req.body.keep
    { $set: { keep: { by: req.user._id, by_name: req.user.username, at: new Date(), note: cleanNote(req.body.note) } } }
  else
    { $unset: { keep: '' } }
  Build.updateMany({ _id: { $in: ids } }, update).exec (err, rs) ->
    return next err if err
    registerAudit(req, res, (if req.body.keep then 'BUILD_KEEP' else 'BUILD_RELEASE'), "#{if req.body.keep then 'Keep' else 'Release'} #{ids.length} builds", 'build', { product: 'UNKNOWN', type: 'UNKNOWN' })
    res.json { updated: rs.nModified ? rs.modifiedCount ? 0, requested: ids.length }

# purge
router.post '/purge/calculate',  (req, res, next) ->
    if (!AccessControl.canAccessUpdateAny(req.user.role, component))
      return res.status(403).json({"error": "You don't have permission to perform this action"})
    if(!req.body.product and !req.body.untilDate)
      res.status(400)
      return res.json {error: "Product is mandatory"}

    if(!req.body.type and !req.body.untilDate)
      res.status(400)
      return res.json {error: "Type is mandatory"}
    
    query = {}
    if(req.body.product)
      query.product = req.body.product

    if(req.body.type)
      query.type = req.body.type
  
    if(req.body.version)
      query.version = req.body.version

    if(req.body.team)
      query.team = req.body.team

    if(req.body.browser)
      query.browser = req.body.browser

    if(req.body.device)
      query.device = req.body.device
    
    if(req.body.platform)
      query.platform = req.body.platform
    
    if(req.body.platform_version)
      query.platform_version = req.body.platform_version

    if(req.body.stage)
      query.stage = req.body.stage

    # Extras: when the key is explicitly present in the body (even as null), treat it as
    # an exact-lane constraint. null/absent extras means "must have no extras".
    # When the key is absent entirely, no extras constraint (broad purge).
    if req.body.hasOwnProperty('extras')
      if req.body.extras
        for k, v of req.body.extras
          query["extras.#{k}"] = v
      else
        query['$or'] = [{ extras: null }, { extras: {} }]
    else if req.body.extras
      # fallback: extras present but hasOwnProperty not supported (shouldn't happen)
      for k, v of req.body.extras
        query["extras.#{k}"] = v

    # Exact-lane matching: when the frontend sends an optional field explicitly as null
    # (using hasOwnProperty), constrain the query to null/missing for that field.
    # This prevents cross-lane data loss (e.g. purging team=null must not affect team=X).
    # Fields omitted entirely (not hasOwnProperty) remain unconstrained for broad purges.
    for field in ['version', 'team', 'browser', 'device', 'platform', 'platform_version', 'stage']
      if req.body.hasOwnProperty(field) and not query[field]?
        query[field] = null

    if(req.body.untilDate)
      untilDate = moment(req.body.untilDate).format()
      query.start_time = { '$lt': new Date(untilDate) }

    if(req.body.fromDate)
      fromDate = moment(req.body.fromDate).format()
      query.start_time = Object.assign({}, query.start_time or {}, { '$gte': new Date(fromDate) })

    Build.find(query).select('_id keep.at').lean().exec((err, found) ->
      if err
        return next err
      # kept builds are never purged: they are left out here and only counted
      builds = (found or []).filter((b) -> not b.keep?.at)
      keptCount = (found or []).length - builds.length
      if not builds or builds.length is 0
        return res.json { builds: [], test_count: 0, kept: keptCount }
      buildIds = builds.map((b) -> b._id)
      # Count tests in batches to avoid huge $in on large lanes, a few batches at a time
      BATCH = 100
      total = 0
      batches = []
      i = 0
      while i < buildIds.length
        batches.push(buildIds.slice(i, i + BATCH))
        i += BATCH
      async.eachLimit batches, 4, ((batch, done) ->
        Test.countDocuments({ build: { '$in': batch } }).exec (err2, count) ->
          return done(err2) if err2
          total += count
          done()
      ), (err3) ->
        return next(err3) if err3
        res.json { builds: buildIds, test_count: total, kept: keptCount }
    )


cleanupOrphanedQuarantineRecords = (purgedBuilds) ->
  # Only clean up quarantine records when the entire product+type lane is wiped out.
  # Checking partial orphans requires loading all remaining build IDs into a $in query
  # which causes OOM/timeout on large lanes. Stale quarantine records are harmless —
  # the evaluator cleans them naturally when the next build runs.
  ptMap = {}
  (purgedBuilds or []).forEach (b) ->
    key = "#{b.product}::#{b.type}"
    ptMap[key] = { product: b.product, type: b.type }
  Object.keys(ptMap).forEach (key) ->
    { product, type } = ptMap[key]
    Build.countDocuments({ product: product, type: type }).exec (err, count) ->
      return if err
      if count == 0
        QuarantinedTest.deleteMany({ product: product, type: type }).exec (err) ->
          if err then logger.error '[quarantine] cleanup error', err

# Purge runs as a background job (PurgeJob + utils/purge_runner): tests first in small adaptive batches, the
# build record last, progress and the measured speed stored on the job. The request only queues it.
purgeRunner = createPurgeRunner(
  Test: Test
  Build: Build
  PurgeJob: PurgeJob
  logger: logger
  onFinished: (job) ->
    cleanupOrphanedQuarantineRecords(job.lanes_touched)
    summary = "Purge #{job.status}: #{job.builds_deleted} builds, #{job.deleted_tests} tests"
    new Audit({
      audit_type: 'BUILD_PURGE_END', action: summary, product: job.product or 'UNKNOWN', type: job.type or 'UNKNOWN',
      username: job.started_by_name or '', user: job.started_by, entity_type: 'build', origin: { job: String(job._id) }
    }).save (err) -> logger.error('cannot create audit', err) if err
)
purgeRunner.startSweeper() unless process.env.NODE_ENV is 'test'

isObjectIdString = (v) -> typeof v is 'string' and /^[0-9a-fA-F]{24}$/.test(v)

router.post '/purge',  (req, res, next) ->
  if (!AccessControl.canAccessDeleteAny(req.user.role,component))
    return res.status(403).json({"error": "You don't have permission to perform this action"})

  buildIds = req.body.builds
  if not Array.isArray(buildIds) or buildIds.length is 0 or not buildIds.every(isObjectIdString)
    return res.status(400).json({ error: 'builds must be a non-empty list of build ids' })
  buildIds = Array.from(new Set(buildIds))
  startPurge = ->
    lane = if req.body.lane and typeof req.body.lane is 'object' then req.body.lane else null
    laneKey = if lane then stableKey(lane) else null
    totalTests = if Number.isFinite(req.body.total_tests) and req.body.total_tests >= 0 then Math.round(req.body.total_tests) else null

    create = ->
      Build.find({ _id: { $in: buildIds } }).select('product type').lean().exec (err, found) ->
        return next err if err
        pairs = {}
        (found or []).forEach (b) -> pairs["#{b.product}::#{b.type}"] = { product: b.product, type: b.type }
        touched = Object.keys(pairs).map (k) -> pairs[k]
        job = new PurgeJob({
          source: 'manual'
          product: if touched.length is 1 then touched[0].product else null
          type: if touched.length is 1 then touched[0].type else null
          lane: lane
          lane_key: laneKey
          lanes_touched: touched
          build_ids: buildIds
          total_builds: buildIds.length
          total_tests: totalTests
          started_by: req.user._id
          started_by_name: req.user.username
          owner: purgeRunner.token
          locked_until: new Date(Date.now() + 2 * 60 * 1000)
        })
        job.save (err2) ->
          return next err2 if err2
          registerAudit(req, res, 'BUILD_PURGE', "Purge started: #{buildIds.length} builds", 'build', { product: job.product or 'UNKNOWN', type: job.type or 'UNKNOWN', origin: { job: String(job._id) } })
          purgeRunner.start(job)
          res.status(202).json { job: toView(job) }

    return create() unless laneKey
    # one purge at a time per lane
    PurgeJob.findOne({ status: 'running', lane_key: laneKey }).exec (err, running) ->
      return next err if err
      if running
        return res.status(409).json({ error: 'A purge is already running for this lane.', job: toView(running) })
      create()

  # a kept build is never purged: release it first (PUT /api/build/:id/keep)
  Build.find({ _id: { $in: buildIds }, 'keep.at': { $ne: null } }).select('_id').limit(50).lean().exec (keptErr, keptBuilds) ->
    return next keptErr if keptErr
    if keptBuilds.length
      return res.status(409).json({ error: 'Some of these builds are kept. Release them first.', kept: keptBuilds.map((b) -> String(b._id)) })
    startPurge()

# Strip steps (Data Management, Level 2): take setup, body and teardown out of the tests of every build older than untilDate, in
# the background, like a purge (small batches, pauses, progress that survives a refresh, Cancel). The test rows and the builds stay;
# each finished build is marked steps_removed_at. Kept builds, builds whose tests are gone and builds already done are left out.
STRIP_MAX_BUILDS = 200000
router.post '/purge/strip-steps', requireRole('admin'), (req, res, next) ->
  cutoff = if req.body.untilDate then new Date(req.body.untilDate) else null
  return res.status(400).json({ error: 'untilDate is required' }) unless req.body.untilDate
  return res.status(400).json({ error: 'untilDate is not a valid date' }) if isNaN(cutoff.getTime())
  PurgeJob.findOne({ status: 'running', kind: 'strip_steps' }).exec (err, running) ->
    return next err if err
    if running
      return res.status(409).json({ error: 'Steps are already being removed.', job: toView(running) })
    query = { start_time: { $lt: cutoff }, 'keep.at': null, steps_removed_at: null, tests_removed_at: null }
    Build.find(query).sort({ start_time: 1 }).limit(STRIP_MAX_BUILDS).select('_id').lean().exec (err2, found) ->
      return next err2 if err2
      return res.json({ job: null, builds: 0 }) if found.length is 0
      job = new PurgeJob({
        source: 'manual'
        kind: 'strip_steps'
        until: cutoff
        build_ids: found.map((b) -> b._id)
        total_builds: found.length
        started_by: req.user._id
        started_by_name: req.user.username
        owner: purgeRunner.token
        locked_until: new Date(Date.now() + 2 * 60 * 1000)
      })
      job.save (err3) ->
        return next err3 if err3
        registerAudit(req, res, 'BUILD_PURGE', "Strip steps started: #{found.length} builds before #{cutoff.toISOString()}", 'build', { product: 'UNKNOWN', type: 'UNKNOWN', origin: { job: String(job._id) } })
        purgeRunner.start(job)
        res.status(202).json { job: toView(job), more: found.length is STRIP_MAX_BUILDS }

# Purge jobs: the running ones and the recent finished ones (kept 7 days), newest first.
router.get '/purge/jobs', (req, res, next) ->
  if (!AccessControl.canAccessReadAny(req.user.role, component))
    return res.status(403).json({"error": "You don't have permission to perform this action"})
  query = {}
  query.status = req.query.status if ['running', 'done', 'cancelled', 'failed'].indexOf(req.query.status) isnt -1
  query.source = req.query.source if ['manual', 'retention', 'emergency'].indexOf(req.query.source) isnt -1
  query.product = String(req.query.product) if req.query.product
  query.type = String(req.query.type) if req.query.type
  limit = Math.min(Math.max(parseInt(req.query.limit) or 20, 1), 100)
  PurgeJob.find(query).select('-build_ids -lane').sort({ started_at: -1 }).limit(limit).lean().exec (err, jobs) ->
    return next err if err
    res.json { jobs: jobs.map(toView) }

router.get '/purge/jobs/:id', (req, res, next) ->
  if (!AccessControl.canAccessReadAny(req.user.role, component))
    return res.status(403).json({"error": "You don't have permission to perform this action"})
  return res.status(404).json({ error: 'Purge job not found' }) unless isObjectIdString(req.params.id)
  PurgeJob.findById(req.params.id).select('-build_ids').lean().exec (err, job) ->
    return next err if err
    return res.status(404).json({ error: 'Purge job not found' }) unless job
    res.json toView(job)

# The runner sees the flag after its current batch and stops; what is already deleted stays deleted.
router.post '/purge/jobs/:id/cancel', (req, res, next) ->
  if (!AccessControl.canAccessDeleteAny(req.user.role, component))
    return res.status(403).json({"error": "You don't have permission to perform this action"})
  return res.status(404).json({ error: 'Purge job not found' }) unless isObjectIdString(req.params.id)
  PurgeJob.findOneAndUpdate({ _id: req.params.id, status: 'running' }, { $set: { cancel_requested: true } }, { new: true }).select('-build_ids').lean().exec (err, job) ->
    return next err if err
    return res.json toView(job) if job
    PurgeJob.findById(req.params.id).select('-build_ids').lean().exec (err2, existing) ->
      return next err2 if err2
      return res.status(404).json({ error: 'Purge job not found' }) unless existing
      res.status(409).json({ error: 'The purge job is not running.', job: toView(existing) })

# page
router.post '/:page/:perPage',  (req, res, next) ->
    if (!req.params.perPage)
      size = 10
    else if (req.params.perPage <= 0)
      size = 10
    else if (req.params.perPage > 50)
      size = 50
    else
      size = parseInt(req.params.perPage);

    page = parseInt(req.params.page)
    if (page < 0)
      response = { error: true, message: "invalid page number, should start with 0" };
      return res.json(response)

    query = {}
    if(req.body.product)
      query.product = req.body.product

    if(req.body.type)
      query.type = req.body.type

    if(req.body.version)
      query.version = req.body.version

    if(req.body.team)
      query.team = req.body.team

    if(req.body.browser)
      query.browser = req.body.browser

    if(req.body.device)
      query.device = req.body.device
    
    if(req.body.platform)
      query.platform = req.body.platform
  
    if(req.body.platform_version)
      query.platform_version = req.body.platform_version

    if(req.body.stage)
      query.stage = req.body.stage

    if(req.body.extras)
      for k, v of req.body.extras
        query["extras.#{k}"] = v

    if(req.body.untilDate)
      untilDate = moment(req.body.untilDate).format()
      query.start_time = {
        '$lt': new Date(untilDate)
      }

    # only the builds an operator or admin pinned (Keep a build), over all pages
    if(req.body.keptOnly is true)
      query['keep.at'] = { '$ne': null }

    pagnition = {
      skip: size * page
    }

    if(req.body.sort)
      sort = req.body.sort
    else
      sort = {start_time: 'desc'}
    # invTest filter and condition
    Build.find(query, {}, pagnition)
    .limit(size)
    .sort(sort)
    .exec (err, builds) ->
      return next(err) if err
      return res.json [] if not builds.length

      async.map builds, (build, cb) ->
        prevQuery = { start_time: { $lt: build.start_time } }
        prevQuery.product = build.product if build.product
        prevQuery.type = build.type if build.type
        prevQuery.version = build.version if build.version
        prevQuery.team = build.team if build.team
        prevQuery.browser = build.browser if build.browser
        prevQuery.device = build.device if build.device
        prevQuery.platform = build.platform if build.platform
        prevQuery.platform_version = build.platform_version if build.platform_version
        prevQuery.stage = build.stage if build.stage
        if build.extras
          build.extras.forEach (v, k) -> prevQuery["extras.#{k}"] = v
        Build.findOne(prevQuery).sort({start_time: -1}).select('_id build start_time status').exec (prevErr, prev) ->
          return cb(prevErr) if prevErr
          obj = build.toObject({ flattenMaps: true })
          obj.aggregate_previous_runs = if prev then [prev] else []
          cb null, obj
      , (mapErr, results) ->
        return next(mapErr) if mapErr
        res.json results

router.post '/search', (req, res, next) ->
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

    if(req.body.extras)
      for k, v of req.body.extras
        cond = {}
        cond["extras.#{k}"] = v
        conditions.push(cond)

    query = { $and : conditions }

  Build.aggregate()
  .sort({start_time:1})
  .match(query)
  .group(
    {
      # _id:  "$_id",
      _id:  {
        product:  "$product",
        type: "$type",
        version: "$version",
        team: "$team",
        browser: "$browser",
        device: "$device",
        platform: "$platform",
        platform_version: "$platform_version",
        stage: "$stage",
        extras: "$extras"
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
      extras: { $last: "$extras"},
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
      extras: "$extras",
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


module.exports = router
