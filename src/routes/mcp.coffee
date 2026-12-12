express = require('express')
mongoose = require('mongoose')
router = express.Router()
{ McpServer } = require('@modelcontextprotocol/sdk/server/mcp.js')
{ StreamableHTTPServerTransport } = require('@modelcontextprotocol/sdk/server/streamableHttp.js')
{ z } = require('zod')
Build = require('../models/build')
Test = require('../models/test')
TestRelation = require('../models/test_relation')
SystemSetting = require('../models/system_setting')
Preset = require('../models/preset')
QuarantinedTest = require('../models/quarantined_test')
InvestigatedTest = require('../models/investigated_test')
McpHeal = require('./mcp_heal')
McpRead = require('./mcp_read')
McpInsights = require('./mcp_insights')
GroupFilter = require('../utils/group_filter')
FailureDigest = require('../utils/failure_digest')
Scorecard = require('../utils/scorecard')

getFrontendUrl = ->
  new Promise((resolve) ->
    SystemSetting.findOne({name: 'SYSTEM_SETTING'}).exec((err, setting) ->
      resolve(if (!err and setting?.notification?.url) then setting.notification.url.replace(/\/$/, '') else '')
    )
  )

buildLaunchUrl = (baseUrl, build) ->
  params = 'product=' + encodeURIComponent(build.product or '') + '&type=' + encodeURIComponent(build.type or '') + '&buildId=' + build._id.toString()
  if build.team             then params += '&team='             + encodeURIComponent(build.team)
  if build.browser          then params += '&browser='          + encodeURIComponent(build.browser)
  if build.device           then params += '&device='           + encodeURIComponent(build.device)
  if build.platform         then params += '&platform='         + encodeURIComponent(build.platform)
  if build.platform_version then params += '&platform_version=' + encodeURIComponent(build.platform_version)
  if build.stage            then params += '&stage='            + encodeURIComponent(build.stage)
  (if baseUrl then baseUrl else '') + '/launches?' + params

# Opens the test in the UI (finds its latest build and lane from the uid)
testUrl = (baseUrl, uid) ->
  (if baseUrl then baseUrl else '') + '/launches?testUid=' + encodeURIComponent(uid or '')

# Opens the test inside the launch of the run it failed in: that launch url plus a search for the test name
testInLaneUrl = (launchUrl, name) ->
  launchUrl + '&search=' + encodeURIComponent(name or '')

# A boolean that also accepts the text "true" / "false" (some MCP clients send every value as text)
looseBoolean = -> z.preprocess(((v) -> if v is 'true' then true else if v is 'false' then false else v), z.boolean())

createMcpServer = ->
  server = new McpServer({ name: 'ureport', version: '1.0.0' })

  escapeRegex = (s) -> s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
  ciExact    = (s) -> new RegExp('^' + escapeRegex(s) + '$', 'i')
  ciPrefix   = (s) -> new RegExp('^' + escapeRegex(s), 'i')
  ciContains = (s) -> new RegExp(escapeRegex(s), 'i')

  resolvePreset = (presetName, callback) ->
    Preset.findOne({ name: ciExact(presetName) }).exec (err, doc) ->
      if err then return callback(err)
      unless doc then return callback(new Error("Preset '#{presetName}' not found"))
      baseQuery =
        product: ciExact(doc.lanes[0].product)
        type:    ciExact(doc.lanes[0].type)
      orClauses = doc.lanes.map (lane) ->
        q = {}
        if lane.version          then q.version          = ciPrefix(lane.version)
        if lane.browser          then q.browser          = ciContains(lane.browser)
        if lane.platform         then q.platform         = ciExact(lane.platform)
        if lane.platform_version then q.platform_version = ciPrefix(lane.platform_version)
        if lane.team             then q.team             = ciExact(lane.team)
        if lane.stage            then q.stage            = ciExact(lane.stage)
        if lane.device           then q.device           = ciExact(lane.device)
        if lane.extras and lane.extras.size > 0
          lane.extras.forEach((val, key) ->
            q['extras.' + key] = ciExact(val)
          )
        q
      finalQuery = Object.assign({}, baseQuery, { '$or': orClauses })
      callback(null, finalQuery)

  liveTestCounts = (buildIds) ->
    new Promise((resolve) ->
      Test.aggregate([
        { $match: { build: { $in: buildIds } } }
        { $sort: { is_rerun: -1, start_time: -1 } }
        { $group: {
          _id: { build: '$build', uid: '$uid' }
          status: { $first: '$status' }
        }}
        { $group: {
          _id: '$_id.build'
          total:   { $sum: 1 }
          pass:    { $sum: { $cond: [{ $in: ['$status', ['PASS', 'RERUN_PASS']] }, 1, 0] } }
          fail:    { $sum: { $cond: [{ $in: ['$status', ['FAIL', 'RERUN_FAIL']] }, 1, 0] } }
          skip:    { $sum: { $cond: [{ $in: ['$status', ['SKIP', 'RERUN_SKIP']] }, 1, 0] } }
          warning: { $sum: { $cond: [{ $eq:  ['$status', 'WARNING'] }, 1, 0] } }
        }}
      ]).exec((err, results) ->
        if err then return resolve({})
        countMap = {}
        results.forEach((r) -> countMap[r._id.toString()] = r)
        resolve(countMap)
      )
    )

  annotateCycleWarnings = (cycles) ->
    maxLanes = Math.max(0, cycles.map((c) -> c.lanes.length)...)
    cycles.forEach((c) ->
      missing = maxLanes - c.lanes.length
      if missing > 0
        c.warning = "#{missing} lane(s) did not run for build ##{c.build_number} (expected #{maxLanes}, got #{c.lanes.length})"
    )
    cycles

  # newest `cycles` build numbers of a query; cycles null = all of them
  getTopBuildNumbers = (query, cycles) ->
    new Promise((resolve, reject) ->
      pipeline = [
        { $match: query }
        { $group: { _id: '$build', maxTime: { $max: '$start_time' } } }
        { $sort: { maxTime: -1 } }
      ]
      if cycles then pipeline.push({ $limit: cycles })
      Build.aggregate(pipeline).exec((err, results) ->
        if err then return reject(err)
        resolve(results.map((r) -> r._id))
      )
    )

  fetchExactBuilds = (query, buildNumbers) ->
    exactQuery = Object.assign({}, query, { build: { $in: buildNumbers } })
    new Promise((resolve, reject) ->
      Build.find(exactQuery)
        .sort({ start_time: -1 })
        .select('_id build version product type start_time end_time browser device platform platform_version team stage extras extras_key keep tests_removed_at steps_removed_at')
        .exec((err, builds) ->
          if err then return reject(err)
          resolve(builds)
        )
    )

  buildResultsFromQuery = (query, limit, grouped = false) ->
    buildsPromise = if grouped
      getTopBuildNumbers(query, limit).then((buildNumbers) ->
        if buildNumbers.length is 0 then Promise.resolve([]) else fetchExactBuilds(query, buildNumbers)
      )
    else
      new Promise((resolve, reject) ->
        Build.find(query)
          .sort({ start_time: -1 })
          .limit(limit)
          .select('_id build version product type start_time end_time browser device platform platform_version team stage extras keep tests_removed_at steps_removed_at')
          .exec((err, builds) ->
            if err then return reject(err)
            resolve(builds)
          )
      )
    Promise.all([getFrontendUrl(), buildsPromise]).then(([frontendUrl, builds]) ->
      if grouped
        buildGroups = {}
        buildOrder = []
        builds.forEach((b) ->
          bn = b.build
          unless buildGroups[bn]
            buildGroups[bn] = []
            buildOrder.push(bn)
          buildGroups[bn].push(b)
        )
        cycles = buildOrder.map((bn) ->
          lanes = buildGroups[bn].map((b) ->
            id: b._id.toString()
            url: buildLaunchUrl(frontendUrl, b)
            build_number: b.build
            product: b.product or ''
            type: b.type or ''
            version: b.version or ''
            team: b.team or ''
            browser: b.browser or ''
            device: b.device or ''
            platform: b.platform or ''
            platform_version: b.platform_version or ''
            stage: b.stage or ''
            start_time: b.start_time
            end_time: b.end_time
            kept: McpRead.keptInfo(b)
            tests_removed_at: b.tests_removed_at or null
            steps_removed_at: b.steps_removed_at or null
          )
          {
            build_number: bn
            start_time: buildGroups[bn][buildGroups[bn].length - 1].start_time
            lanes: lanes
          }
        )
        annotateCycleWarnings(cycles)
        { content: [{ type: 'text', text: JSON.stringify({ total_cycles: cycles.length, cycles: cycles }, null, 2) }] }
      else
        items = builds.map((b) ->
          id: b._id.toString()
          url: buildLaunchUrl(frontendUrl, b)
          build_number: b.build
          product: b.product or ''
          type: b.type or ''
          version: b.version or ''
          start_time: b.start_time
          end_time: b.end_time
          browser: b.browser or ''
          device: b.device or ''
          platform: b.platform or ''
          platform_version: b.platform_version or ''
          team: b.team or ''
          stage: b.stage or ''
          kept: McpRead.keptInfo(b)
          tests_removed_at: b.tests_removed_at or null
          steps_removed_at: b.steps_removed_at or null
        )
        { content: [{ type: 'text', text: JSON.stringify(items, null, 2) }] }
    )

  server.tool('list_builds',
    'List recent builds using a saved preset. Results are grouped by build cycle — each cycle contains all lanes (team/browser/device combos) that ran together. Always call list_presets first to get available preset names, then call this tool with the chosen preset name. Do NOT guess or infer a preset name — it must come from the list_presets result. To answer "what ran today", pass since_hours (e.g. 24) or since/before (ISO 8601 with offset) to keep only cycles that started in that window. Each lane has `kept` (who kept the build and why, or null: a kept build is never deleted by data retention or a purge) `tests_removed_at` (set when data retention deleted the tests of an old build; the build and its totals stay) and `steps_removed_at` (set when it took only the steps out of the tests: the test rows, errors and history stay, but include_steps of get_test_detail has no steps).',
    Object.assign({
      preset: z.string()
      cycles: z.number().int().min(1).max(10).optional().default(3)
    }, McpRead.timeSchema),
    ({ preset, cycles, since, since_hours, before }) ->
      range = McpRead.timeRange({ since, since_hours, before })
      new Promise((resolve, reject) ->
        resolvePreset(preset, (err, query) ->
          if err then return reject(err)
          resolve(McpRead.applyTime(query, range))
        )
      ).then((query) -> buildResultsFromQuery(query, cycles, true))
  )

  server.tool('search_builds',
    'List recent builds using explicit filters. Use this only when the user has provided specific, exact filter values (product, type, version, browser, device, platform, team, stage). For general requests like "show me builds", use list_presets + list_builds instead. All string filters are case-insensitive. Use since_hours, or since/before (ISO 8601 with offset), to keep only builds that started in a time window, e.g. today. Each build has `kept` (who kept it and why, or null) `tests_removed_at` (set when data retention deleted its tests) and `steps_removed_at` (set when it removed only the steps of its tests).',
    {
      product:  z.string().optional()
      type:     z.string().optional()
      version:  z.string().optional()
      browser:  z.string().optional()
      device:   z.string().optional()
      platform: z.string().optional()
      team:     z.string().optional()
      stage:    z.string().optional()
      limit:    z.number().int().min(1).max(50).optional().default(10)
      since:       McpRead.timeSchema.since
      since_hours: McpRead.timeSchema.since_hours
      before:      McpRead.timeSchema.before
    },
    ({ product, type, version, browser, device, platform, team, stage, limit, since, since_hours, before }) ->
      q = {}
      if product  then q.product  = ciExact(product)
      if type     then q.type     = ciExact(type)
      if version  then q.version  = ciPrefix(version)
      if browser  then q.browser  = ciContains(browser)
      if device   then q.device   = ciExact(device)
      if platform then q.platform = ciExact(platform)
      if team     then q.team     = ciExact(team)
      if stage    then q.stage    = ciExact(stage)
      McpRead.applyTime(q, McpRead.timeRange({ since, since_hours, before }))
      buildResultsFromQuery(q, limit)
  )

  server.tool('list_presets',
    'List all saved presets. Returns preset names, descriptions and lanes: the filters of each preset (product, type, version, browser, platform, platform_version, team, stage, device, extras), so you can check what a preset covers (e.g. which stage). Call this before list_builds or get_statistics when the user wants to filter by preset but has not specified a preset name. If the result is an empty array, inform the user that no presets are configured and ask them to specify filters directly (product, type, platform, team, etc.).',
    {},
    () ->
      new Promise((resolve, reject) ->
        Preset.find({}).select('name description lanes').sort({ name: 1 }).lean().exec((err, presets) ->
          if err then return reject(err)
          items = presets.map((p) ->
            lanes = (p.lanes or []).map((l) ->
              out = {}
              ['product', 'type', 'version', 'browser', 'platform', 'platform_version', 'team', 'stage', 'device'].forEach((k) -> if l[k] then out[k] = l[k])
              extras = if l.extras instanceof Map then Object.fromEntries(l.extras) else (l.extras or {})
              if Object.keys(extras).length > 0 then out.extras = extras
              out
            )
            { name: p.name, description: p.description or '', lanes: lanes }
          )
          resolve({ content: [{ type: 'text', text: JSON.stringify(items, null, 2) }] })
        )
      )
  )

  server.tool('get_tests',
    'Get tests for a build. Use name for substring match on test name. Use file/path to filter by test file or path. Use statuses (array) to filter by one or more statuses, e.g. ["FAIL","RERUN_FAIL"]. For relation-based filters (component, team, tag, or any custom field like Region or TicketId), provide product+type and use component/team/tag/custom_key+custom_value — call get_relation_fields first to discover available fields. Each filter searches both TestRelation metadata and test.info overrides. Use custom_value alone (without custom_key) for a broad search across all custom fields by value — useful when you don\'t know the field name (e.g. searching for "PROJ-123" across all custom fields). Use group_filter + group (both) to keep only the tests of one group of a Settings group filter such as "Owner" (names from get_relation_fields); this narrows the result together with the other filters. Each test carries groups ({ "Owner": ["Team A"] }, empty list = unowned). Result is { total_matching, returned, offset, tests }; page with limit + offset. Set latest_only true to get one row per test with its final status (a rerun replaces the original run), which matches the pass/fail counts; leave it false to see every run. Each test carries relations (file, path, tags, components, teams, customs) and its quarantine / assignment / investigated state; set include_stack_trace true for the stack trace. For one test in depth (history, flakiness, steps) use get_test_detail.',
    {
      build_id:     z.string()
      product:      z.string()
      type:         z.string()
      statuses:     z.array(z.enum(['PASS','FAIL','SKIP','WARNING','RERUN_PASS','RERUN_FAIL','RERUN_SKIP'])).optional()
      name:         z.string().optional()
      file:         z.string().optional()
      path:         z.string().optional()
      tag:          z.string().optional()
      component:    z.string().optional()
      team:         z.string().optional()
      custom_key:   z.string().optional()
      custom_value: z.string().optional()
      group_filter: z.string().optional().describe('Name of a Settings group filter (group_filters in get_relation_fields), e.g. "Owner". Use with group.')
      group:        z.string().optional().describe('With group_filter: only tests that belong to this group of the filter (e.g. one owner)')
      limit:        z.number().int().min(1).max(200).optional().default(50)
      offset:       z.number().int().min(0).optional().default(0).describe('Skip this many matches (paging). Use total_matching in the result to know when to stop.')
      latest_only:  z.boolean().optional().default(false).describe('true = one row per test uid with its final status in the build (a rerun replaces the original run), which is how pass/fail counts are computed. Use it for "what is failing now"; statuses then filters the final status.')
      include_stack_trace: z.boolean().optional().default(false).describe('Add stack_trace (cut at 4000 chars) and failure_token to each test')
      include_context: z.boolean().optional().default(true).describe('Add relations (file, path, tags, components, teams, customs) and quarantine / assignment / investigated state to each test')
    },
    ({ build_id, product, type, statuses, name, file, path, tag, component, team, custom_key, custom_value, group_filter, group, limit, offset, latest_only, include_stack_trace, include_context }) ->
      if (group_filter and not group) or (group and not group_filter)
        throw new Error('group_filter and group go together: give both or neither')
      hasRelationFilter = tag or component or team or custom_value or file or path
      hasExactRelationFilter = tag or component or team or (custom_key and custom_value) or file or path
      uidsPromise = if hasExactRelationFilter
        new Promise((resolve, reject) ->
          rq = {}
          if product then rq.product = ciExact(product)
          if type    then rq.type    = ciExact(type)
          if tag       then rq['tags.name']       = ciContains(tag)
          if component then rq['components.name'] = ciContains(component)
          if team      then rq['teams.name']      = ciContains(team)
          if file      then rq.file               = ciContains(file)
          if path      then rq.path               = ciContains(path)
          if custom_key and custom_value and /^[a-zA-Z0-9_]+$/.test(custom_key)
            rq['customs.' + custom_key] = ciExact(custom_value)
          TestRelation.find(rq).select('uid').exec((err, relations) ->
            if err then return reject(err)
            resolve(relations.map((r) -> r.uid))
          )
        )
      else
        Promise.resolve(null)
      broadCustomPromise = if custom_value and not custom_key
        containsPattern = ciContains(custom_value)
        exactPattern = ciExact(custom_value)
        reserved = { tags: 1, teams: 1, components: 1, file: 1, path: 1, duration: 1, description: 1, quickInfo: 1, browser: 1, device: 1 }
        rq = {}
        if product then rq.product = ciExact(product)
        if type    then rq.type    = ciExact(type)
        relationsPromise = new Promise((res) ->
          TestRelation.find(rq).select('uid customs').lean().exec((err, relations) ->
            if err then return res([])
            uids = []
            relations.forEach((r) ->
              if r.customs
                matched = Object.values(r.customs).some((v) ->
                  vals = if Array.isArray(v) then v else [v]
                  vals.some((val) -> containsPattern.test(String(val)))
                )
                if matched then uids.push(r.uid)
            )
            res(uids)
          )
        )
        infoPromise = new Promise((res) ->
          Test.find({ build: build_id, info: { $exists: true, $ne: null } })
            .select('uid info').lean()
            .exec((err, tests) ->
              if err then return res([])
              uids = []
              tests.forEach((t) ->
                if t.info
                  matched = Object.keys(t.info).some((k) ->
                    return false if reserved[k]
                    v = t.info[k]
                    vals = if Array.isArray(v) then v else [v]
                    vals.some((val) -> containsPattern.test(String(val)))
                  )
                  if matched then uids.push(t.uid)
              )
              res(uids)
            )
        )
        Promise.all([relationsPromise, infoPromise]).then(([relationUids, infoUids]) ->
          Array.from(new Set(relationUids.concat(infoUids)))
        )
      else
        Promise.resolve(null)
      # group filter: tests whose relation value (of the filter's type) is one of the group's values; ANDed with the other filters
      groupCondPromise = if group_filter
        McpRead.loadGroupFilters(ciExact(product), ciExact(type)).then((filters) ->
          g = GroupFilter.findGroup(filters, group_filter, group)
          if g.error then throw new Error(g.error)
          isCustom = g.type not in ['components', 'teams', 'tags']
          if isCustom and not /^[a-zA-Z0-9_]+$/.test(g.type)
            throw new Error("Group filter '#{g.filter_name}' is on custom key '#{g.type}', which cannot be queried")
          values = g.values.map(ciExact)
          rq = { product: ciExact(product), type: ciExact(type) }
          rq[if isCustom then 'customs.' + g.type else g.type + '.name'] = { $in: values }
          new Promise((resolve, reject) ->
            TestRelation.find(rq).select('uid').lean().exec((err, relations) ->
              if err then return reject(err)
              cond = { $or: [{ uid: { $in: relations.map((r) -> r.uid) } }] }
              infoCond = {}
              infoCond['info.' + g.type] = { $in: values }
              cond['$or'].push(infoCond)
              resolve(cond)
            )
          )
        )
      else
        Promise.resolve(null)
      Promise.all([uidsPromise, broadCustomPromise, groupCondPromise]).then(([uids, broadResult, groupCond]) ->
        new Promise((resolve, reject) ->
          query = { build: build_id }
          if groupCond then query['$and'] = [groupCond]
          if statuses and statuses.length > 0
            query.status = if statuses.length is 1 then statuses[0] else { $in: statuses }
          if name   then query.name   = ciContains(name)
          if hasRelationFilter
            orConditions = []
            if uids and uids.length > 0 then orConditions.push({ uid: { $in: uids } })
            if tag       then orConditions.push({ 'info.tags':       ciContains(tag) })
            if component then orConditions.push({ 'info.components': ciContains(component) })
            if team      then orConditions.push({ 'info.teams':      ciContains(team) })
            if file      then orConditions.push({ 'info.file':       ciContains(file) })
            if path      then orConditions.push({ 'info.path':       ciContains(path) })
            if custom_key and custom_value
              infoCondition = {}
              infoCondition['info.' + custom_key] = ciContains(custom_value)
              orConditions.push(infoCondition)
            if broadResult and broadResult.length > 0
              orConditions.push({ uid: { $in: broadResult } })
            if orConditions.length > 0
              query['$or'] = orConditions
            else
              query.uid = { $in: [] }
          # one row per run, or one row per uid with the final status (reruns win) when latest_only
          pageP = if latest_only
            base = { build: new mongoose.Types.ObjectId(build_id) }
            if name then base.name = query.name
            if query['$or'] then base['$or'] = query['$or']
            if query.uid then base.uid = query.uid
            if query['$and'] then base['$and'] = query['$and']
            pipeline = [
              { $match: base }
              { $sort: { is_rerun: -1, start_time: -1 } }
              { $group: {
                _id: '$uid'
                tid: { $first: '$_id' }
                name: { $first: '$name' }
                status: { $first: '$status' }
                is_rerun: { $first: '$is_rerun' }
                error_message: { $first: '$failure.error_message' }
                stack_trace: { $first: '$failure.stack_trace' }
                token: { $first: '$failure.token' }
                info: { $first: '$info' }
                start_time: { $first: '$start_time' }
                end_time: { $first: '$end_time' }
              }}
            ]
            if statuses and statuses.length > 0 then pipeline.push({ $match: { status: { $in: statuses } } })
            Promise.all([
              new Promise((res, rej) -> Test.aggregate(pipeline.concat([{ $count: 'n' }])).exec((err, r) -> if err then rej(err) else res(if r.length then r[0].n else 0)))
              new Promise((res, rej) -> Test.aggregate(pipeline.concat([{ $sort: { name: 1, _id: 1 } }, { $skip: offset }, { $limit: limit }])).exec((err, rows) ->
                if err then return rej(err)
                res(rows.map((r) ->
                  _id: r.tid, uid: r._id, name: r.name, status: r.status, is_rerun: r.is_rerun, info: r.info
                  start_time: r.start_time, end_time: r.end_time
                  failure: { error_message: r.error_message, stack_trace: r.stack_trace, token: r.token }
                ))
              ))
            ])
          else
            Promise.all([
              new Promise((res, rej) -> Test.countDocuments(query).exec((err, n) -> if err then rej(err) else res(n)))
              new Promise((res, rej) ->
                Test.find(query)
                  .sort({ name: 1, start_time: -1 })
                  .skip(offset)
                  .limit(limit)
                  .select('uid name status is_rerun failure.error_message failure.stack_trace failure.token info start_time end_time')
                  .lean()
                  .exec((err, tests) -> if err then rej(err) else res(tests))
              )
            ])
          pageP.then(([total, tests]) ->
            infoByUid = {}
            tests.forEach((t) -> infoByUid[t.uid] = t.info)
            Promise.all([
              McpHeal.healForTests(tests, ciExact(product), ciExact(type))
              if include_context then McpRead.enrichUids(tests.map((t) -> t.uid), ciExact(product), ciExact(type), infoByUid) else Promise.resolve({})
            ]).then(([heals, ctx]) ->
              items = tests.map((t, i) ->
                item =
                  uid: t.uid
                  name: t.name
                  status: t.status
                  is_rerun: t.is_rerun or false
                  error_message: (t.failure and t.failure.error_message) or null
                  start_time: t.start_time
                  end_time: t.end_time
                if include_stack_trace
                  st = (t.failure and t.failure.stack_trace) or null
                  item.stack_trace = if st and st.length > 4000 then st.substring(0, 4000) + '… [truncated, ' + (st.length - 4000) + ' more chars; get_test_detail has up to 8000]' else st
                  item.failure_token = (t.failure and t.failure.token) or null
                if include_context and ctx[t.uid]
                  Object.assign(item, ctx[t.uid])
                Object.assign(item, heals[i])
              )
              resolve({ content: [{ type: 'text', text: JSON.stringify({ total_matching: total, returned: items.length, offset: offset, latest_only: latest_only, tests: items }, null, 2) }] })
            )
          , reject)
        )
      )
  )

  server.tool('get_relation_fields',
    'Discover available relation metadata for a product/type before using relation filters in get_tests. Returns distinct tag names, component names, team names, and custom field keys from both TestRelation (e.g. Region, TicketId) and test.info overrides. Also returns group_filters: the group filters configured in Settings for the lane, e.g. "Owner" mapping components (or teams / tags / a custom key) to owner groups, as [{ name, type, groups: [{ name, values }] }]. Use their name and a group name with group_filter / group in get_tests and get_failure_summary, and read each test\'s groups field to see who owns it. Note that tags / components / teams may be empty when the lane relies on group filters or custom fields. Call this first whenever a user asks to filter tests by something that might be a relation attribute (partner, squad, owner, ticket, etc.).',
    {
      product: z.string()
      type:    z.string()
    },
    ({ product, type }) ->
      rq = { product: ciExact(product), type: ciExact(type) }
      tagsPromise = new Promise((resolve) ->
        TestRelation.distinct('tags.name', rq).exec((err, vals) ->
          resolve(if err then [] else vals.filter(Boolean).sort())
        )
      )
      componentsPromise = new Promise((resolve) ->
        TestRelation.distinct('components.name', rq).exec((err, vals) ->
          resolve(if err then [] else vals.filter(Boolean).sort())
        )
      )
      teamsPromise = new Promise((resolve) ->
        TestRelation.distinct('teams.name', rq).exec((err, vals) ->
          resolve(if err then [] else vals.filter(Boolean).sort())
        )
      )
      relationCustomKeysPromise = new Promise((resolve) ->
        TestRelation.aggregate([
          { $match: rq }
          { $project: { customKeys: { $objectToArray: '$customs' } } }
          { $unwind: '$customKeys' }
          { $group: { _id: '$customKeys.k' } }
          { $sort: { _id: 1 } }
        ]).exec((err, results) ->
          if err then return resolve([])
          resolve(results.map((r) -> r._id).filter(Boolean))
        )
      )
      infoKeysPromise = new Promise((resolve) ->
        Build.find({ product: ciExact(product), type: ciExact(type) })
          .sort({ start_time: -1 })
          .limit(1)
          .select('_id')
          .exec((err, builds) ->
            if err or not builds.length then return resolve([])
            Test.find({ build: builds[0]._id, info: { $exists: true, $ne: null } })
              .select('info')
              .limit(100)
              .exec((err2, tests) ->
                if err2 then return resolve([])
                keys = {}
                reservedKeys = { tags: true, teams: true, components: true, file: true, path: true, duration: true, description: true, quickInfo: true, browser: true, device: true }
                tests.forEach((t) ->
                  if t.info
                    Object.keys(t.info).forEach((k) ->
                      if not reservedKeys[k] then keys[k] = true
                    )
                )
                resolve(Object.keys(keys).sort())
              )
          )
      )
      groupFiltersPromise = McpRead.loadGroupFilters(rq.product, rq.type)
      Promise.all([tagsPromise, componentsPromise, teamsPromise, relationCustomKeysPromise, infoKeysPromise, groupFiltersPromise]).then(([tags, components, teams, relationCustomKeys, infoKeys, groupFilters]) ->
        allCustomKeys = Array.from(new Set(relationCustomKeys.concat(infoKeys))).sort()
        {
          content: [{
            type: 'text'
            text: JSON.stringify({ tags, components, teams, custom_keys: allCustomKeys, group_filters: GroupFilter.describeGroupFilters(groupFilters) }, null, 2)
          }]
        }
      )
  )

  # The quarantine list as it is NOW: active records of each build's product + type whose scope fits the build's
  # lane, the same list the UI hides by default. Resolves { uidsByBuild: { buildId: Set of uids }, allUids: [uid] }.
  quarantineUidsFor = (builds) ->
    empty = { uidsByBuild: {}, allUids: [] }
    if builds.length is 0 then return Promise.resolve(empty)
    seen = {}
    pairs = []
    builds.forEach((b) ->
      k = "#{b.product}|#{b.type}"
      unless seen[k]
        seen[k] = true
        pairs.push({ product: b.product, type: b.type })
    )
    new Promise((resolve) ->
      QuarantinedTest.find({ $or: pairs, is_active: true }).select('uid product type scope').lean().exec((err, records) ->
        if err or records.length is 0 then return resolve(empty)
        uidsByBuild = {}
        allUids = {}
        builds.forEach((b) ->
          set = new Set()
          records.forEach((r) -> if Scorecard.quarantineAppliesToBuild(r, b) then set.add(r.uid))
          if set.size > 0
            uidsByBuild[b._id.toString()] = set
            set.forEach((u) -> allUids[u] = true)
        )
        resolve({ uidsByBuild: uidsByBuild, allUids: Object.keys(allUids) })
      )
    )

  # Quarantine counts per build id: the quarantine list (see quarantineUidsFor) applied to the newest result of
  # each test in the build. Resolves { buildId: { total, pass, fail, skip } }.
  quarantineCountsFor = (builds, quarantine) ->
    if quarantine.allUids.length is 0 then return Promise.resolve({})
    new Promise((resolve) ->
      Test.aggregate([
        { $match: { build: { $in: builds.map((b) -> b._id) }, uid: { $in: quarantine.allUids } } }
        { $sort: { is_rerun: -1, start_time: -1 } }
        { $group: { _id: { build: '$build', uid: '$uid' }, status: { $first: '$status' } } }
      ]).exec((err, rows) ->
        if err then return resolve({})
        out = {}
        rows.forEach((r) ->
          id = r._id.build.toString()
          set = quarantine.uidsByBuild[id]
          unless set and set.has(r._id.uid) then return
          c = out[id] ?= { total: 0, pass: 0, fail: 0, skip: 0 }
          c.total += 1
          if r.status in ['PASS', 'RERUN_PASS'] then c.pass += 1
          else if r.status in ['FAIL', 'RERUN_FAIL'] then c.fail += 1
          else if r.status in ['SKIP', 'RERUN_SKIP'] then c.skip += 1
        )
        resolve(out)
      )
    )

  # Failing tests of the builds (newest result of each test is a fail) split into analyzed (the test has an
  # investigation, by a person or an automatic triage) and not analyzed. Failing tests that are quarantined are
  # left out, the UI hides them. Resolves { buildId: { failed_investigated, failed_auto_triaged, failed_unanalyzed, _unanalyzed } }.
  failureAnalysisFor = (builds, quarantine) ->
    if builds.length is 0 then return Promise.resolve({})
    byId = {}
    builds.forEach((b) -> byId[b._id.toString()] = b)
    new Promise((resolve) ->
      Test.aggregate([
        { $match: { build: { $in: builds.map((b) -> b._id) } } }
        { $sort: { is_rerun: -1, start_time: -1 } }
        { $group: { _id: { build: '$build', uid: '$uid' }, status: { $first: '$status' }, name: { $first: '$name' } } }
        { $match: { status: { $in: ['FAIL', 'RERUN_FAIL'] } } }
      ]).allowDiskUse(true).exec((err, rows) ->
        if err or rows.length is 0 then return resolve({})
        failing = rows.map((r) ->
          b = byId[r._id.build.toString()]
          { buildId: r._id.build.toString(), product: b.product, type: b.type, uid: r._id.uid, name: r.name }
        )
        seen = {}
        pairs = []
        failing.forEach((f) ->
          k = "#{f.product}|#{f.type}"
          unless seen[k]
            seen[k] = true
            pairs.push({ product: f.product, type: f.type })
        )
        uids = Array.from(new Set(failing.map((f) -> f.uid)))
        InvestigatedTest.find({ $or: pairs, uid: { $in: uids } }).select('uid product type is_auto_triaged').lean().exec((err2, docs) ->
          investigated = new Map()
          if not err2
            docs.forEach((d) ->
              key = Scorecard.testKey(d.product, d.type, d.uid)
              prev = investigated.get(key)
              # a person's investigation wins over an automatic one
              if not prev or (prev.auto and not d.is_auto_triaged) then investigated.set(key, { auto: d.is_auto_triaged is true })
            )
          resolve(Scorecard.classifyFailures(failing, quarantine.uidsByBuild, investigated))
        )
      )
    )

  # Counts of the builds matching a query. limit = number of cycles (grouped) or builds (flat); null = no limit.
  # grouped resolves { cycles }, flat resolves { builds }. opts.excludeSkipped takes skips out of the rates.
  statisticsData = (query, limit, grouped, opts = {}) ->
    resultsPromise = if grouped
      getTopBuildNumbers(query, limit).then((buildNumbers) ->
        # every lane of those build numbers, also the ones that started outside the time window: a night
        # that runs across the window edge (or Toronto midnight) must not be cut in two
        if buildNumbers.length is 0 then Promise.resolve([]) else fetchExactBuilds(opts.laneQuery or query, buildNumbers)
      )
    else
      new Promise((resolve, reject) ->
        cursor = Build.find(query).sort({ start_time: -1 })
        if limit then cursor = cursor.limit(limit)
        cursor
          .select('_id build version product type start_time browser device platform platform_version team stage extras_key')
          .exec((err, results) ->
            if err then return reject(err)
            resolve(results)
          )
      )
    Promise.all([getFrontendUrl(), resultsPromise]).then(([frontendUrl, results]) ->
      buildIds = results.map((b) -> b._id)
      quarantineUidsFor(results).then((quarantine) ->
        Promise.all([
          liveTestCounts(buildIds)
          quarantineCountsFor(results, quarantine)
          (if opts.analysis then failureAnalysisFor(results, quarantine) else Promise.resolve({}))
        ])
      ).then(([countMap, quarantineMap, analysisMap]) ->
        makeLaneStat = (b) ->
          counts = countMap[b._id.toString()] or { total: 0, pass: 0, fail: 0, skip: 0, warning: 0 }
          q = quarantineMap[b._id.toString()] or { total: 0, pass: 0, fail: 0, skip: 0 }
          sums = {
            total: counts.total, pass: counts.pass, fail: counts.fail, skip: counts.skip, warning: counts.warning
            quarantined_total: q.total, quarantined_pass: q.pass, quarantined_fail: q.fail, quarantined_skip: q.skip
          }
          if opts.analysis
            a = analysisMap[b._id.toString()] or { failed_investigated: 0, failed_auto_triaged: 0, failed_unanalyzed: 0, _unanalyzed: [] }
            sums.failed_investigated = a.failed_investigated
            sums.failed_auto_triaged = a.failed_auto_triaged
            sums.failed_unanalyzed = a.failed_unanalyzed
            sums._unanalyzed = a._unanalyzed
          rates = Scorecard.withRates(sums, opts.excludeSkipped)
          Object.assign({
            build_number: b.build
            url: buildLaunchUrl(frontendUrl, b)
            product: b.product or ''
            type: b.type or ''
            version: b.version or ''
            team: b.team or ''
            browser: b.browser or ''
            device: b.device or ''
            platform: b.platform or ''
            platform_version: b.platform_version or ''
            stage: b.stage or ''
          }, rates, {
            did_not_run: counts.total is 0
            start_time: b.start_time
          })

        if grouped
          buildGroups = {}
          buildOrder = []
          results.forEach((b) ->
            bn = b.build
            unless buildGroups[bn]
              buildGroups[bn] = []
              buildOrder.push(bn)
            buildGroups[bn].push(b)
          )
          cycles = buildOrder.map((bn) ->
            lanes = buildGroups[bn].map(makeLaneStat)
            {
              build_number: bn
              start_time: buildGroups[bn][buildGroups[bn].length - 1].start_time
              lanes_did_not_run: lanes.filter((l) -> l.did_not_run).length
              combined: Scorecard.sumLanes(lanes, opts.excludeSkipped)
              lanes: lanes
            }
          )
          # a cycle belongs to the window its earliest lane started in
          if opts.range then cycles = cycles.filter((c) -> Scorecard.startedInRange(c.start_time, opts.range))
          annotateCycleWarnings(cycles)
          FailureDigest.addLaneDeltas(cycles)
          { cycles }
        else
          { builds: results.map(makeLaneStat) }
      )
    )

  jsonReply = (obj) -> { content: [{ type: 'text', text: JSON.stringify(obj, null, 2) }] }

  # from / to are Toronto calendar days (to = that whole day); they win over since / before
  statisticsRange = ({ since, since_hours, before, from, to }) ->
    args = { since, since_hours, before }
    if from then args.since = Scorecard.parseBound('from', from, false).toISOString()
    if to   then args.before = Scorecard.parseBound('to', to, true).toISOString()
    McpRead.timeRange(args)

  countingRules = (excludeSkipped, analysis, skipIncomplete) ->
    rules = Object.assign({}, Scorecard.COUNTING_RULES)
    if skipIncomplete then rules.incomplete_cycles = Scorecard.INCOMPLETE_RULE
    if analysis then rules.failure_analysis = Scorecard.ANALYSIS_RULE
    rules.skipped = if excludeSkipped then 'Skipped tests are left out of every total and rate (exclude_skipped is true).' else 'Skipped tests are in the total and count as not passed (exclude_skipped is false).'
    rules

  server.tool('get_statistics',
    'Get pass/fail statistics for recent builds using a saved preset (or several presets, e.g. a UI one and an API one, merged). Results are grouped by build cycle: each cycle shows a combined pass rate plus per-lane breakdown. Counts are computed from live test data (accurate, reflects reruns). Every lane, cycle and period has pass_rate (raw) and pass_rate_excl_quarantine = (pass - quarantined_pass) / (total - quarantined_total), plus quarantined_total / quarantined_pass / quarantined_fail / quarantined_skip. Quarantine is the list as it is NOW (the same list the UI hides by default), not as it was at run time. This is the number of the UI with quarantine hidden. Each lane carries previous_build_number, previous_pass_rate and pass_rate_delta (points, null when the older cycle has no such lane) against the same lane in the next older cycle; the combined line has the same. A lane with no tests has did_not_run true and is left out of every total. Always call list_presets first to get available preset names, then call this tool with the chosen preset name. Do NOT guess or infer a preset name; it must come from the list_presets result. For a snapshot, leave out the dates: the latest cycles (cycles, default 3, max 10). For a past period pass from and to (dates in Toronto time, to = that whole day, no cycle cap): the result is then rolled up per day (group_by day, default when a date is given) or per Sunday to Saturday week (group_by week). A period sums the tests of all its cycles (total pass / total tests, not an average of rates) and has groups: the same sums per product + type (e.g. UI vs API). Set exclude_skipped to take skipped tests out of every total. Set summary_only to get only the combined numbers (no lanes, no groups), a much smaller answer. Set skip_incomplete to leave out runs that stopped early (a cycle where fewer than 90% of the lanes of the fullest cycle ran: a run still in progress, a lone-lane rerun): a snapshot then returns the latest complete cycles, and the skipped ones are listed in skipped_incomplete_cycles. Without it a run in progress is returned as the latest cycle with only the lanes done so far. Set include_failure_analysis to count the failing tests nobody has analyzed: every lane, cycle and period then has failed_investigated (failing tests with an investigation, by a person or an automatic triage), failed_auto_triaged (the automatic ones, a part of failed_investigated) and failed_unanalyzed (failing tests with no investigation, quarantined ones left out). Over a period failed_unanalyzed adds up the runs; failed_unanalyzed_distinct counts each test once and unanalyzed_tests lists the first 50 (uid, name, product, type, failed_in = in how many lane runs it failed). Assigned is not analyzed. Quarantine and investigations are read as they are now. The result has counting_rules that state how the numbers are counted. Use since_hours, or since/before (ISO 8601 with offset), to keep only cycles that started in a time window.',
    Object.assign({
      preset: z.union([z.string(), z.array(z.string()).min(1).max(10)]).describe('Preset name from list_presets, or a list of names to merge (e.g. the UI and the API nightly)')
      cycles: z.number().int().min(1).max(10).optional().default(3).describe('Latest cycles to read. Ignored when from or to is given.')
      from:   z.string().optional().describe('First day, YYYY-MM-DD in Toronto time (start of that day). No cycle cap. Wins over since.')
      to:     z.string().optional().describe('Last day, YYYY-MM-DD in Toronto time (the whole day is included). Wins over before.')
      group_by: z.enum(['cycle', 'day', 'week']).optional().describe('cycle = one entry per build cycle (default). day = per Toronto day. week = per Sunday to Saturday week. Default is day when from or to is given.')
      exclude_skipped: looseBoolean().optional().default(false).describe('true = skipped tests are left out of the totals and rates')
      summary_only: looseBoolean().optional().default(false).describe('true = combined numbers only, no lanes and no groups')
      skip_incomplete: looseBoolean().optional().default(false).describe('true = leave out runs that stopped early: a cycle where fewer than 90% of the lanes of the fullest cycle ran (a run still in progress, a lone-lane rerun). A snapshot then returns the latest complete cycles. The skipped ones are listed in skipped_incomplete_cycles.')
      include_failure_analysis: looseBoolean().optional().default(false).describe('true = also count the failing tests with and without an investigation (failed_investigated, failed_auto_triaged, failed_unanalyzed, failed_unanalyzed_distinct and the list unanalyzed_tests). Reads every test of the runs, so it is slower on a long period.')
    }, McpRead.timeSchema),
    ({ preset, cycles, since, since_hours, before, from, to, group_by, exclude_skipped, summary_only, skip_incomplete, include_failure_analysis }) ->
      range = statisticsRange({ since, since_hours, before, from, to })
      wantCycles = cycles
      # skipping runs that stopped early needs a few more cycles to choose from (same as get_new_failures)
      limit = if from or to then null else if skip_incomplete then Math.min(cycles + 5, 10) else cycles
      skippedIncomplete = []
      groupBy = group_by or (if from or to then 'day' else 'cycle')
      presets = if Array.isArray(preset) then preset else [preset]
      # some MCP clients send a list as text: '["a","b"]'
      if presets.length is 1 and typeof presets[0] is 'string' and presets[0].trim().charAt(0) is '['
        try
          parsed = JSON.parse(presets[0])
          if Array.isArray(parsed) and parsed.length > 0 then presets = parsed.map((n) -> String(n))
        catch e
          # not a list: keep it as a preset name
      Promise.all(presets.map((name) ->
        new Promise((resolve, reject) ->
          resolvePreset(name, (err, q) ->
            if err then return reject(err)
            resolve({ lane: q, timed: McpRead.applyTime(Object.assign({}, q), range) })
          )
        ).then((qs) -> statisticsData(qs.timed, limit, true, { excludeSkipped: exclude_skipped, laneQuery: qs.lane, range: range, analysis: include_failure_analysis })).then((data) ->
          data.cycles.forEach((c) -> c.preset = name)
          if not skip_incomplete then return data.cycles
          split = Scorecard.splitIncomplete(data.cycles)
          kept = split.complete
          if not (from or to) then kept = kept.slice(0, wantCycles)
          # the change against the older cycle must compare complete cycles
          FailureDigest.addLaneDeltas(kept)
          split.skipped.forEach((s) -> skippedIncomplete.push(Object.assign({ preset: name }, s)))
          kept
        )
      )).then((lists) ->
        cycles = [].concat(lists...)
        cycles.sort((a, b) -> new Date(b.start_time) - new Date(a.start_time))
        lanes = []
        cycles.forEach((c) -> c.lanes.forEach((l) -> lanes.push(l)))
        out =
          timezone: Scorecard.TIMEZONE
          range: McpRead.describeRange(range)
          group_by: groupBy
          exclude_skipped: exclude_skipped
          counting_rules: countingRules(exclude_skipped, include_failure_analysis, skip_incomplete)
          combined: Scorecard.sumLanes(lanes, exclude_skipped)
        if skip_incomplete then out.skipped_incomplete_cycles = skippedIncomplete
        if include_failure_analysis
          d = Scorecard.distinctUnanalyzed(lanes, 50)
          out.combined.failed_unanalyzed_distinct = d.count
          if not summary_only then out.combined.unanalyzed_tests = d.tests
        if groupBy is 'cycle'
          out.total_cycles = cycles.length
          out.cycles = cycles
        else
          periods = Scorecard.rollup(cycles, groupBy, exclude_skipped)
          if summary_only then periods.forEach((p) -> delete p.groups; delete p.unanalyzed_tests)
          out.total_periods = periods.length
          out.periods = periods
        # the lists of tests are only used for the distinct count
        cycles.forEach((c) -> c.lanes.forEach((l) -> delete l._unanalyzed))
        if groupBy is 'cycle' and summary_only then cycles.forEach((c) -> delete c.lanes)
        jsonReply(out)
      )
  )

  server.tool('search_statistics',
    'Get pass/fail statistics using explicit filters. Returns a flat list of individual builds sorted by time. Each build has pass_rate (raw), pass_rate_excl_quarantine and the quarantined_* counts (quarantine = the list as it is now, the one the UI hides by default), and did_not_run true when it has no tests. Use this only when the user has provided specific, exact filter values (product, type, version, browser, device, platform, team, stage). For general requests or multi-lane presets, use list_presets + get_statistics instead (it also rolls up per day or week). All string filters are case-insensitive. Use from and to (dates in Toronto time, to = that whole day, no build cap), or since_hours, or since/before (ISO 8601 with offset), to keep only builds that started in a time window. Set exclude_skipped to take skipped tests out of the totals.',
    {
      product:  z.string().optional()
      type:     z.string().optional()
      version:  z.string().optional()
      browser:  z.string().optional()
      device:   z.string().optional()
      platform: z.string().optional()
      team:     z.string().optional()
      stage:    z.string().optional()
      builds:   z.number().int().min(1).max(50).optional().default(10).describe('Latest builds to read. Ignored when from or to is given.')
      from:     z.string().optional().describe('First day, YYYY-MM-DD in Toronto time. No build cap.')
      to:       z.string().optional().describe('Last day, YYYY-MM-DD in Toronto time (the whole day is included).')
      exclude_skipped: looseBoolean().optional().default(false).describe('true = skipped tests are left out of the totals and rates')
      since:       McpRead.timeSchema.since
      since_hours: McpRead.timeSchema.since_hours
      before:      McpRead.timeSchema.before
    },
    ({ product, type, version, browser, device, platform, team, stage, builds, from, to, exclude_skipped, since, since_hours, before }) ->
      q = {}
      if product  then q.product  = ciExact(product)
      if type     then q.type     = ciExact(type)
      if version  then q.version  = ciPrefix(version)
      if browser  then q.browser  = ciContains(browser)
      if device   then q.device   = ciExact(device)
      if platform then q.platform = ciExact(platform)
      if team     then q.team     = ciExact(team)
      if stage    then q.stage    = ciExact(stage)
      McpRead.applyTime(q, statisticsRange({ since, since_hours, before, from, to }))
      statisticsData(q, (if from or to then null else builds), false, { excludeSkipped: exclude_skipped }).then((data) ->
        buildStats = data.builds
        rates = buildStats.filter((b) -> b.pass_rate isnt null).map((b) -> b.pass_rate)
        avgPassRate = if rates.length > 0 then Math.round(rates.reduce(((a, b) -> a + b), 0) / rates.length * 10) / 10 else null
        jsonReply({ total_builds: buildStats.length, avg_pass_rate: avgPassRate, counting_rules: countingRules(exclude_skipped), builds: buildStats })
      )
  )

  server.tool('get_new_failures',
    'Find tests that newly failed in the latest build cycle compared to previous cycles for a preset. Requires at least 2 cycles of history. Always call list_presets first to get preset names. IMPORTANT: After presenting the results to the user, always ask: "Would you like me to save an AI analysis prompt for these new failures as a local .md file?" If the user says yes, generate and save a .md file using this exact template:\n\n## Build Context\nPreset: {preset} | Latest build: {latest_build_number} | Compared against: {compared_against}\n\n## New Failures ({total_new_failures} tests)\n\n[Group tests by error_message. For each group:]\n### Group N — X test(s)\nError: "{error_message}"\nStack trace (include the FULL stack_trace text — do NOT truncate, Playwright call logs are essential for diagnosis):\n{full stack_trace}\nTests affected:\n  - {name} [uid: {uid}] — failed in: {failed_in_lanes[].label joined by ", "}{if file: " ({file})"}\n\n> Note: test source code is not included. Paste relevant test file contents if deeper analysis is needed.\n\n## Task\n1. For each group, what is the most likely root cause?\n2. Which groups likely share the same underlying issue?\n3. What should be investigated first (highest impact / easiest fix)?\n4. Which failures look like environment/infra issues vs code bugs vs test flakiness?\n\n## Instructions\n- Reproduce each failure locally by running the affected test(s) or tracing the code path.\n- If you have access to the repository, locate the relevant source files.\n- If the root cause is clear and the fix is safe, apply it directly.\n- If multiple groups share a root cause, fix them together.\n- If reproduction or a fix requires clarification, ask before proceeding.\n- Each failure may carry heal (the Auto-Heal signal for this run) and heal_history_count. Do not re-fix a test whose heal.status is pr_created (a fix PR exists, see heal.pr_url) or completed (it passed on rerun, usually flaky); list them in the report instead. A bug_confirmed status is a known product bug. In flight statuses (pending, queued, running, open, claimed) mean auto-heal is still working. Call get_heal_signal with heal.signal_id for the details. Each failure also carries relations (file, path, tags, components, teams, customs) and its quarantine / assignment / investigated state, so skip tests that are already quarantined, assigned or investigated. groups on each failure ({ "Owner": ["Team A"] }, empty list = unowned) comes from the Settings group filters; use it as the owner. Pass skip_incomplete true so a run that stopped early (a cycle where fewer than 90% of the lanes of the fullest cycle ran) is not used as the latest or as a baseline; the ignored builds are listed in skipped_incomplete_cycles. Each lane in failed_in_lanes has build_id and url (link to the launch). Set compact true to drop stack traces and custom fields when there are many failures (the full response can be very large). investigated.is_auto_triaged tells an automatic triage from a human one. Each failure has handled (quarantined, assigned or investigated by a person) and the result has handled_count; set only_unhandled true to get just the failures nobody has picked up. A new failure is one that failed in the latest cycle and in none of the compared ones; The result also has handled_breakdown (how many are quarantined, assigned, investigated by a person, only auto-triaged, unhandled) and error_groups (all new failures grouped by error message with handled / unhandled counts and sample tests), both over every new failure even when only_unhandled or compact is set, so a shared cause shows up without listing the handled ones. Each error group lists its lanes, owner groups and teams, and ids such as session ids are ignored when grouping; error_groups_limit / error_groups_offset page through the groups. new_failures_by_lane counts the new failures per lane. Each failure has test_url (opens the test in the launch of the lane it failed in; error_groups_samples sets how many sample tests each group lists). Set history_cycles N to see how often each new failure failed in the N cycles before the compared ones (earlier_failures); get_failure_summary has first_failed_build inside a time window.',
    {
      preset: z.string()
      cycles: z.number().int().min(2).max(5).optional().default(2).describe('Cycles to look at, the latest included: the latest cycle is compared with the cycles before it (3 = the latest against the 2 before it)')
      only_unhandled: z.boolean().optional().default(false).describe('true = return only failures nobody has picked up: not quarantined, not assigned and not investigated by a person (auto-triage alone does not count as handled). handled_count says how many were left out.')
      compact: z.boolean().optional().default(false).describe('true = leave out stack_trace and the relation custom fields of each failure (the response is much smaller; use get_test_detail with the uid for the full failure)')
      error_groups_limit: z.number().int().min(1).max(100).optional().default(10).describe('How many error_groups to return (default 10); error_groups_offset pages through the rest (total_groups says how many there are)')
      error_groups_samples: z.number().int().min(1).max(20).optional().default(3).describe('Sample tests listed per error group (default 3)')
      error_groups_offset: z.number().int().min(0).optional().default(0).describe('Skip this many error_groups (paging)')
      history_cycles: z.number().int().min(0).max(30).optional().default(0).describe('0 = off. N = also look at the N cycles before the compared ones and add earlier_failures to each new failure: how many of those cycles it failed in, the last and the first of them. Tells a first-ever failure from one that comes back every few days.')
      skip_incomplete: z.boolean().optional().default(false).describe('true = ignore cycles where fewer than 90% of the lanes of the fullest recent cycle ran (a run that stopped early, a lone-lane rerun), so a partial run is neither the latest nor a baseline. The ignored build numbers are returned in skipped_incomplete_cycles.')
    },
    ({ preset, cycles, skip_incomplete, compact, only_unhandled, history_cycles, error_groups_limit, error_groups_samples, error_groups_offset }) ->
      frontendUrl = ''
      new Promise((resolve, reject) ->
        resolvePreset(preset, (err, query) ->
          if err then return reject(err)
          resolve(query)
        )
      ).then((query) ->
        getFrontendUrl().then((u) ->
          frontendUrl = u
          query
        )
      ).then((query) ->
        baseCount = if skip_incomplete then Math.min(cycles + 5, 10) else cycles
        fetchCount = baseCount + history_cycles
        getTopBuildNumbers(query, fetchCount).then((fetchedNumbers) ->
          if fetchedNumbers.length < 2
            return { content: [{ type: 'text', text: JSON.stringify({ error: 'Not enough build cycles found — need at least 2 to compare' }, null, 2) }] }
          fetchExactBuilds(query, fetchedNumbers).then((fetchedBuilds) ->
            baseNumbers = fetchedNumbers.slice(0, baseCount)
            buildNumbers = baseNumbers
            skippedIncomplete = []
            if skip_incomplete
              laneCount = {}
              fetchedBuilds.forEach((b) -> laneCount[b.build] = (laneCount[b.build] or 0) + 1)
              maxLanes = Math.max(0, baseNumbers.map((bn) -> laneCount[bn] or 0)...)
              # Same 90% rule as get_statistics: one missing lane of a long list does not drop a night
              expectedLanes = Math.ceil(maxLanes * 0.9)
              skippedIncomplete = baseNumbers.filter((bn) -> (laneCount[bn] or 0) < expectedLanes)
              buildNumbers = baseNumbers.filter((bn) -> (laneCount[bn] or 0) >= expectedLanes).slice(0, cycles)
              if buildNumbers.length < 2
                return { content: [{ type: 'text', text: JSON.stringify({ error: 'Not enough complete build cycles found — need at least 2 to compare', skipped_incomplete_cycles: skippedIncomplete }, null, 2) }] }
            builds = fetchedBuilds.filter((b) -> buildNumbers.indexOf(b.build) >= 0)
            latestBN    = buildNumbers[0]
            previousBNs = buildNumbers.slice(1)

            latestBuilds   = builds.filter((b) -> b.build is latestBN)
            previousBuilds = builds.filter((b) -> previousBNs.indexOf(b.build) >= 0)

            latestBuildIds   = latestBuilds.map((b) -> b._id)
            previousBuildIds = previousBuilds.map((b) -> b._id)
            allBuildIds      = latestBuildIds.concat(previousBuildIds)

            buildLaneMap = {}
            builds.forEach((b) ->
              parts = [b.team, b.browser, b.device, b.platform, b.stage].filter((v) -> v and v.length > 0)
              if b.extras and b.extras.size > 0
                b.extras.forEach((val) -> if val then parts.push(val))
              buildLaneMap[b._id.toString()] =
                build_id: b._id.toString()
                url:      buildLaunchUrl(frontendUrl, b)
                build_number: b.build
                team:     b.team     or ''
                browser:  b.browser  or ''
                device:   b.device   or ''
                platform: b.platform or ''
                stage:    b.stage    or ''
                label:    if parts.length > 0 then parts.join('/') else 'default'
            )

            latestSet   = new Set(latestBuildIds.map((id) -> id.toString()))
            previousSet = new Set(previousBuildIds.map((id) -> id.toString()))

            new Promise((resolve2, reject2) ->
              Test.aggregate([
                { $match: { build: { $in: allBuildIds } } }
                { $sort: { is_rerun: -1, start_time: -1 } }
                { $group: {
                  _id: { build: '$build', uid: '$uid' }
                  status: { $first: '$status' }
                  name:   { $first: '$name' }
                  error_message: { $first: '$failure.error_message' }
                  stack_trace:   { $first: '$failure.stack_trace' }
                  file:          { $first: '$info.file' }
                  path:          { $first: '$info.path' }
                }}
                { $match: { status: { $in: ['FAIL', 'RERUN_FAIL'] } } }
              ]).exec((err, results) ->
                if err then return reject2(err)

                byUid = {}
                results.forEach((r) ->
                  uid     = r._id.uid
                  buildId = r._id.build.toString()
                  unless byUid[uid]
                    byUid[uid] = { name: r.name, error_message: r.error_message or null, stack_trace: r.stack_trace or null, file: r.file or null, path: r.path or null, latestLanes: [], inPrevious: false }
                  if latestSet.has(buildId)
                    byUid[uid].latestLanes.push(buildLaneMap[buildId])
                    if r.name          then byUid[uid].name = r.name
                    if r.error_message then byUid[uid].error_message = r.error_message
                    if r.stack_trace   then byUid[uid].stack_trace = r.stack_trace
                    if r.file          then byUid[uid].file = r.file
                    if r.path          then byUid[uid].path = r.path
                  if previousSet.has(buildId)
                    byUid[uid].inPrevious = true
                )

                newFailures = []
                Object.keys(byUid).forEach((uid) ->
                  info = byUid[uid]
                  if info.latestLanes.length > 0 and not info.inPrevious
                    newFailures.push({
                      uid: uid
                      name: info.name
                      error_message: info.error_message
                      stack_trace: info.stack_trace
                      file: info.file
                      path: info.path
                      failed_in_lanes: info.latestLanes
                    })
                )

                withHeal = (done) ->
                  if newFailures.length is 0 or latestBuilds.length is 0 then return done()
                  uidsOfFailures = newFailures.map((f) -> f.uid)
                  laneProduct = ciExact(latestBuilds[0].product)
                  laneType = ciExact(latestBuilds[0].type)
                  Promise.all([
                    McpHeal.healForNewFailures(uidsOfFailures, latestBuildIds, laneProduct, laneType)
                    McpRead.enrichUids(uidsOfFailures, laneProduct, laneType)
                  ]).then(([heals, ctx]) ->
                    newFailures.forEach((f) ->
                      Object.assign(f, ctx[f.uid])
                      Object.assign(f, heals[f.uid])
                      f.test_url = if f.failed_in_lanes?[0]?.url then testInLaneUrl(f.failed_in_lanes[0].url, f.name) else testUrl(frontendUrl, f.uid)
                      # handled = someone has picked it up: quarantined, assigned, or investigated by a person (auto-triage alone is not)
                      f.handled = Boolean(f.quarantine or f.assignment or (f.investigated and not f.investigated.is_auto_triaged))
                    )
                    done()
                  , reject2)

                # earlier_failures: in how many of the cycles before the compared ones each new failure failed
                withHistory = (done) ->
                  if history_cycles is 0 or newFailures.length is 0 then return done()
                  oldestIdx = fetchedNumbers.indexOf(buildNumbers[buildNumbers.length - 1])
                  historyNumbers = fetchedNumbers.slice(oldestIdx + 1, oldestIdx + 1 + history_cycles)
                  numberById = {}
                  historyBuilds = fetchedBuilds.filter((b) -> historyNumbers.indexOf(b.build) >= 0)
                  historyBuilds.forEach((b) -> numberById[b._id.toString()] = b.build)
                  Test.aggregate([
                    { $match: { build: { $in: historyBuilds.map((b) -> b._id) }, uid: { $in: newFailures.map((f) -> f.uid) } } }
                    { $sort: { is_rerun: -1, start_time: -1 } }
                    { $group: { _id: { build: '$build', uid: '$uid' }, status: { $first: '$status' } } }
                    { $match: { status: { $in: ['FAIL', 'RERUN_FAIL'] } } }
                  ]).exec((errH, rows) ->
                    if errH then return reject2(errH)
                    failedBy = {}
                    rows.forEach((r) ->
                      bn = numberById[r._id.build.toString()]
                      if bn? then (failedBy[r._id.uid] ?= []).push(bn)
                    )
                    newFailures.forEach((f) ->
                      nums = failedBy[f.uid] or []
                      f.earlier_failures =
                        window_cycles: historyNumbers.length
                        failed_in_cycles: nums.length
                        last_failed_build: if nums.length then Math.max(nums...) else null
                        first_failed_build: if nums.length then Math.min(nums...) else null
                    )
                    done()
                  )

                buildResult = -> withHistory(-> withHeal(->
                  totalNew = newFailures.length
                  handledCount = newFailures.filter((f) -> f.handled).length
                  handledBreakdown = FailureDigest.handledBreakdown(newFailures)
                  errorGroups = FailureDigest.errorGroups(newFailures, error_groups_limit, 200, error_groups_samples, error_groups_offset)
                  byLane = FailureDigest.laneCounts(newFailures)
                  if only_unhandled
                    newFailures = newFailures.filter((f) -> not f.handled)
                  if compact
                    newFailures.forEach((f) ->
                      delete f.stack_trace
                      if f.relations then f.relations = Object.assign({}, f.relations, { customs: {} })
                    )
                  resolve2({
                    content: [{
                      type: 'text'
                      text: JSON.stringify({
                        latest_build_number: latestBN
                        compared_against: previousBNs
                        skipped_incomplete_cycles: skippedIncomplete
                        total_new_failures: totalNew
                        handled_count: handledCount
                        handled_breakdown: handledBreakdown
                        error_groups: errorGroups
                        new_failures_by_lane: byLane
                        returned: newFailures.length
                        new_failures: newFailures
                      }, null, 2)
                    }]
                  })
                ))

                missingUids = newFailures.filter((f) -> not f.file and not f.path).map((f) -> f.uid)
                if missingUids.length is 0
                  return buildResult()

                TestRelation.find({ uid: { $in: missingUids } }).select('uid file path').lean().exec((err2, relations) ->
                  unless err2
                    relMap = {}
                    relations.forEach((r) -> relMap[r.uid] = r)
                    newFailures.forEach((f) ->
                      if not f.file and not f.path and relMap[f.uid]
                        f.file = relMap[f.uid].file or null
                        f.path = relMap[f.uid].path or null
                    )
                  buildResult()
                )
              )
            )
          )
        )
      )
  )

  McpHeal.register(server, { ciExact: ciExact })
  McpInsights.register(server)
  McpRead.register(server, {
    ciExact: ciExact
    ciPrefix: ciPrefix
    ciContains: ciContains
    resolvePreset: resolvePreset
    liveTestCounts: liveTestCounts
    getFrontendUrl: getFrontendUrl
    buildLaunchUrl: buildLaunchUrl
    testUrl: testUrl
    testInLaneUrl: testInLaneUrl
  })

  server

router.post '/', (req, res) ->
  req.headers['accept'] = 'application/json, text/event-stream'
  server = createMcpServer()
  transport = new StreamableHTTPServerTransport({ sessionIdGenerator: undefined })
  res.on('close', -> transport.close())
  p = server.connect(transport)
  p.then(->
    transport.handleRequest(req, res, req.body)
  )

module.exports = router
