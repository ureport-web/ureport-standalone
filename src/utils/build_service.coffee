# Build creation and build close, shared by the build routes and the JUnit import.
# The logic used to live inline in routes/build.coffee; it is moved here unchanged so that
# every way of sending results creates and closes builds the same way.
#
# createBuildService takes its collaborators so unit tests can pass fakes; the default
# export is wired to the real models.
{ extrasToKey } = require('./extras_key')

createBuildService = (deps = {}) ->
  Build = deps.Build or require('../models/build')
  Test = deps.Test or require('../models/test')
  cache = deps.cache or require('../lib/cache')
  evaluator = deps.evaluator or require('./quarantine_evaluator')
  hooks = deps.hooks or require('../lib/plugin_hooks')
  ObjectId = deps.ObjectId or require('mongoose').Types.ObjectId

  # Lane identity query: build number, archive flag, product, type, every lane field
  # (an absent field matches null) and extras_key.
  buildLaneQuery = (body) ->
    isArchive = body.is_archive || false

    conditions = [ {build: body.build}, {is_archive : isArchive}]
    conditions.push({ $or : [{product: body.product}] })
    conditions.push({ $or : [{type: body.type}] })

    for field in ['version', 'team', 'browser', 'device', 'platform', 'platform_version', 'stage']
      clause = {}
      clause[field] = if body[field] then body[field] else null
      conditions.push({ $or : [clause] })

    # extras are part of the lane identity: different extras -> different build.
    # Builds created before extras_key existed have it unset; `null` matches those, treated as ''.
    extrasKey = extrasToKey(body.extras)
    if(extrasKey)
      conditions.push({ extras_key: extrasKey })
    else
      conditions.push({ extras_key: { $in: ['', null] } })

    { $and : conditions }

  # Find the build for this lane and number and update it, or create it.
  # Callback: (err, build). The caller has already checked product, type and build.
  findOrCreateBuild = (body, callback) ->
    Build.findOne(buildLaneQuery(body)).
    exec((err, foundBuild) ->
      if(err)
        return callback err

      if(foundBuild)
        Build.updateAttributes(foundBuild, body)
        Build.updateStatus(foundBuild, body.status)
        foundBuild.save((err, rs) ->
          if(err)
            return callback err
          cache.del "test:v2:#{foundBuild._id}"
          cache.del "entity:others:#{foundBuild.product}:#{foundBuild.type}"
          callback null, rs
        )
      else
        foundBuild = Build.initBuild(body)
        Build.updateStatus(foundBuild, body.status)

        foundBuild.save((err, rs) ->
          if err
            return callback err
          cache.del "entity:others:#{body.product}:#{body.type}"
          callback null, rs
        )
    )

  # Calculate the status of a build from its tests (last row per uid, by start_time then _id),
  # and, unless `update` is false (dry run), save it on the build.
  # Callback: (err, result), result.code is one of
  #   'OK'        result.status, result.end_time; result.failedUids (FAIL or SKIP uids) only when
  #               options.withFailedUids is true (the quality gate), so a huge failure never builds a list
  #   'NO_TESTS'  the build has no tests
  #   'NO_BUILD'  update was requested but the build does not exist
  # After a real close the callback runs first; quarantine evaluation and the
  # onBuildComplete hook run after it, so a slow evaluation does not delay the response.
  okResult = (status, endTime, failedUids) ->
    result = { code: 'OK', status: status, end_time: endTime }
    result.failedUids = failedUids if failedUids
    result

  closeBuild = (buildId, options, callback) ->
    isUpdateBuild = if options.update == undefined then true else options.update

    # Get last status per uid (single group pass)
    Test.aggregate([
      { $match: { $and: [ { build: { $in: [ObjectId(buildId)] } } ] } },
      { $sort: { start_time: 1, _id: 1 } },
      { $group: { _id: '$uid', status: { $last: '$status' } } }
    ]).exec (err, uidCols) ->
      if err
        return callback err

      if uidCols.length == 0
        return callback null, { code: 'NO_TESTS' }

      rs = { total: 0, pass: 0, fail: 0, skip: 0 }
      failedUids = if options.withFailedUids then [] else null

      uidCols.forEach (item) ->
        if item.status
          statusKey = item.status.toLowerCase().replace('rerun_', '')
          rs[statusKey] = (rs[statusKey] or 0) + 1
          rs.total += 1
        if failedUids and (item.status == 'FAIL' or item.status == 'SKIP')
          failedUids.push item._id

      if isUpdateBuild != true
        return callback null, okResult(rs, Date.now(), failedUids)

      Build.findOne({_id: buildId}).exec (err, foundBuild) ->
        if err
          return callback err

        if !foundBuild
          return callback null, { code: 'NO_BUILD' }

        foundBuild.status = rs
        foundBuild.prev_end_time = foundBuild.end_time  # save previous run's end_time before overwriting
        foundBuild.end_time = Date.now()
        foundBuild.save (err, sbuild) ->
          if err
            return callback err
          cache.del "test:v2:#{foundBuild._id}"
          result = okResult(rs, foundBuild.end_time, failedUids)
          result.build = foundBuild
          callback null, result
          evaluator.evaluateQuarantineRules(foundBuild)
          hooks.emit('onBuildComplete', { build: foundBuild, statusSummary: rs })

  { buildLaneQuery, findOrCreateBuild, closeBuild }

module.exports = createBuildService()
module.exports.createBuildService = createBuildService
