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
{ extrasToKey } = require('../utils/extras_key')
{ requireRole } = require('../utils/route_guards')
{ matchForLanes } = require('../utils/latest_status_query')
cache = require('../lib/cache')
component = 'build'

Setting = require('../models/setting')
TestRelation = require('../models/test_relation')
User = require('../models/user')
logger = require('../utils/logger')
QuarantinedTest = require('../models/quarantined_test')
evaluator = require('../utils/quarantine_evaluator')
hooks = require('../lib/plugin_hooks')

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

  isArchive = req.body.is_archive || false

  conditions = [ {build: req.body.build}, {is_archive : isArchive}]
  conditions.push({ $or : [{product: req.body.product}] })
  conditions.push({ $or : [{type: req.body.type}] })

  if(req.body.version)
    conditions.push({ $or : [{version:req.body.version}] })
  else
    conditions.push({ $or : [{version: null}] })

  if(req.body.team)
    conditions.push({ $or : [{team: req.body.team}] })
  else
    conditions.push({ $or : [{team: null}] })

  if(req.body.browser)
    conditions.push({ $or : [{browser: req.body.browser}] })
  else
    conditions.push({ $or : [{browser: null}] })

  if(req.body.device)
    conditions.push({ $or : [{device: req.body.device}] })
  else
    conditions.push({ $or : [{device: null}] })

  if(req.body.platform)
    conditions.push({ $or : [{platform: req.body.platform}] })
  else
    conditions.push({ $or : [{platform: null}] })

  if(req.body.platform_version)
    conditions.push({ $or : [{platform_version: req.body.platform_version}] })
  else
    conditions.push({ $or : [{platform_version: null}] })

  if(req.body.stage)
    conditions.push({ $or : [{stage: req.body.stage}] })
  else
    conditions.push({ $or : [{stage: null}] })

  # extras are part of the lane identity: different extras -> different build.
  # Builds created before extras_key existed have it unset; `null` matches those, treated as ''.
  extrasKey = extrasToKey(req.body.extras)
  if(extrasKey)
    conditions.push({ extras_key: extrasKey })
  else
    conditions.push({ extras_key: { $in: ['', null] } })

  query = {
      $and : conditions
  }
  Build.findOne(query).
  exec((err, foundBuild) ->
    if(err)
      return next err

    if(foundBuild)
      Build.updateAttributes(foundBuild,req.body)
      Build.updateStatus(foundBuild, req.body.status)
      foundBuild.save((err, rs) ->
        if(err)
          return next err
        cache.del "test:v2:#{foundBuild._id}"
        cache.del "entity:others:#{foundBuild.product}:#{foundBuild.type}"
        res.json rs
      )
    else
      foundBuild = Build.initBuild(req.body)
      Build.updateStatus(foundBuild, req.body.status)

      foundBuild.save((err, rs) ->
        if err
          return next err
        cache.del "entity:others:#{req.body.product}:#{req.body.type}"
        res.json rs
      )
  );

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

  if(req.body.is_update_build_status == undefined)
    isUpdateBuild = true
  else
    isUpdateBuild = req.body.is_update_build_status

  # Get last status per uid (single group pass)
  Test.aggregate([
    { $match: { $and: [ { build: { $in: [ObjectId(req.params.id)] } } ] } },
    { $sort: { start_time: 1, _id: 1 } },
    { $group: { _id: '$uid', status: { $last: '$status' } } }
  ]).exec (err, uidCols) ->
    if err
      return next err

    if uidCols.length > 0
      rs = { total: 0, pass: 0, fail: 0, skip: 0 }
      failedUids = []

      uidCols.forEach (item) ->
        if item.status
          statusKey = item.status.toLowerCase().replace('rerun_', '')
          rs[statusKey] = (rs[statusKey] or 0) + 1
          rs.total += 1
        if item.status == 'FAIL' or item.status == 'SKIP'
          failedUids.push item._id

      if isUpdateBuild == true
        Build.findOne({_id: req.params.id}).exec (err, foundBuild) ->
          if err
            return next err

          if foundBuild
            foundBuild.status = rs
            foundBuild.prev_end_time = foundBuild.end_time  # save previous run's end_time before overwriting
            foundBuild.end_time = Date.now()
            foundBuild.save (err, sbuild) ->
              if err
                return next err
              cache.del "test:v2:#{foundBuild._id}"
              res.json {
                status: rs,
                end_time: foundBuild.end_time
              }
              evaluator.evaluateQuarantineRules(foundBuild)
              hooks.emit('onBuildComplete', { build: foundBuild, statusSummary: rs })
          else
            res.status(404)
            res.json {message: "Cannot find build id " + req.params.id}
      else
        res.json { status: rs, end_time: Date.now()}
    else
      res.status(404)
      res.json {message: "Cannot find any tests with build id " + req.params.id}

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

    Build.find(query)
    .count()
    .exec((err, count) ->
      if err
        return next(err)
      res.json count
    );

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

    Build.find(query).select('_id').lean().exec((err, builds) ->
      if err
        return next err
      if not builds or builds.length is 0
        return res.json { builds: [], test_count: 0 }
      buildIds = builds.map((b) -> b._id)
      # Count tests in batches to avoid huge $in on large lanes
      BATCH = 100
      total = 0
      batches = []
      i = 0
      while i < buildIds.length
        batches.push(buildIds.slice(i, i + BATCH))
        i += BATCH
      countNext = (idx) ->
        if idx >= batches.length
          return res.json { builds: buildIds, test_count: total }
        Test.countDocuments({ build: { '$in': batches[idx] } }).exec (err2, count) ->
          if err2 then return next err2
          total += count
          countNext(idx + 1)
      countNext(0)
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

router.post '/purge',  (req, res, next) ->
  if (!AccessControl.canAccessDeleteAny(req.user.role,component))
    return res.status(403).json({"error": "You don't have permission to perform this action"})

  buildIds = req.body.builds
  Build.find({ _id: { $in: buildIds } }).select('product type').exec (err, purgedBuilds) ->
    if err
      return next err
    Build.deleteMany({ _id: { $in: buildIds } }).exec (err, rsBuild) ->
      if err
        return next err
      Test.deleteMany({ build: { $in: buildIds } }).exec (err, rs) ->
        if err
          return next err
        res.json rs
        cleanupOrphanedQuarantineRecords(purgedBuilds)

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
