{ z } = require('zod')
Build            = require('../models/build')
Test             = require('../models/test')
TestRelation     = require('../models/test_relation')
QuarantinedTest  = require('../models/quarantined_test')
Assignment       = require('../models/assignment')
InvestigatedTest = require('../models/investigated_test')
User             = require('../models/user')
McpHeal          = require('./mcp_heal')
Setting          = require('../models/setting')
SystemSetting    = require('../models/system_setting')
GroupFilter      = require('../utils/group_filter')
TrackingUrl      = require('../utils/tracking_url')

# Read-only lookup tools for the MCP server: failure summary, test detail, history, quarantine, assignments,
# investigated tests, product list and launch detail, plus helpers shared with the tools in mcp.coffee
# (time window, relation / workflow context). Nothing here creates, changes or deletes data.

{ cut, reply } = McpHeal

FAIL_STATUSES = ['FAIL', 'RERUN_FAIL']
PASS_STATUSES = ['PASS', 'RERUN_PASS']
# keys of test.info that are relation / display data, not custom fields (same list as get_relation_fields)
RESERVED_INFO_KEYS = { tags: 1, teams: 1, components: 1, file: 1, path: 1, duration: 1, description: 1, quickInfo: 1, browser: 1, device: 1 }

failCond = (field, yes_, no_) -> { $cond: [{ $in: [field, FAIL_STATUSES] }, yes_, no_] }

# ── time window ──────────────────────────────────────────────────────────────

timeSchema =
  since:       z.string().optional().describe('Only builds that started at or after this ISO 8601 time, e.g. 2026-11-20T00:00:00-05:00. A date without an offset is read as UTC. For "today" in the user\'s time zone pass a full ISO time with the offset, or use since_hours.')
  since_hours: z.number().int().min(1).max(8760).optional().describe('Only builds that started in the last N hours (24 = last day). Ignored when since is given.')
  before:      z.string().optional().describe('Only builds that started before this ISO 8601 time (exclusive).')

parseWhen = (label, value) ->
  d = new Date(value)
  if isNaN(d.getTime()) then throw new Error("#{label} is not a valid ISO 8601 date/time: #{value}")
  d

timeRange = (args) ->
  since = null
  if args.since then since = parseWhen('since', args.since)
  else if args.since_hours then since = new Date(Date.now() - args.since_hours * 60 * 60 * 1000)
  before = if args.before then parseWhen('before', args.before) else null
  { since: since, before: before }

# Adds the window to a Build query (mutates and returns it)
applyTime = (query, range) ->
  if range.since or range.before
    cond = {}
    if range.since  then cond['$gte'] = range.since
    if range.before then cond['$lt']  = range.before
    query.start_time = cond
  query

describeRange = (range) ->
  { since: range.since or null, before: range.before or null }

# ── lane filters ─────────────────────────────────────────────────────────────

laneSchema =
  preset:   z.string().optional().describe('Preset name from list_presets. Use this OR product+type. Version, browser, device, platform, team and stage given together with a preset narrow it to matching lanes.')
  product:  z.string().optional()
  type:     z.string().optional()
  version:  z.string().optional()
  browser:  z.string().optional()
  device:   z.string().optional()
  platform: z.string().optional()
  team:     z.string().optional()
  stage:    z.string().optional()

# Build query from a preset or from explicit filters. `h` carries ciExact / ciPrefix / ciContains / resolvePreset.
laneQuery = (args, h) ->
  new Promise((resolve, reject) ->
    if args.preset
      # explicit filters narrow the preset (ANDed with its lanes), e.g. preset + team = one lane family of the preset
      return h.resolvePreset(args.preset, (err, q) ->
        if err then return reject(err)
        if args.version  then q.version  = h.ciPrefix(args.version)
        if args.browser  then q.browser  = h.ciContains(args.browser)
        if args.device   then q.device   = h.ciExact(args.device)
        if args.platform then q.platform = h.ciExact(args.platform)
        if args.team     then q.team     = h.ciExact(args.team)
        if args.stage    then q.stage    = h.ciExact(args.stage)
        resolve(q)
      )
    q = {}
    if args.product  then q.product  = h.ciExact(args.product)
    if args.type     then q.type     = h.ciExact(args.type)
    if args.version  then q.version  = h.ciPrefix(args.version)
    if args.browser  then q.browser  = h.ciContains(args.browser)
    if args.device   then q.device   = h.ciExact(args.device)
    if args.platform then q.platform = h.ciExact(args.platform)
    if args.team     then q.team     = h.ciExact(args.team)
    if args.stage    then q.stage    = h.ciExact(args.stage)
    unless q.product or q.type
      return reject(new Error('Provide a preset (from list_presets) or at least product and type'))
    resolve(q)
  )

laneLabel = (b) ->
  parts = [b.team, b.browser, b.device, b.platform, b.stage].filter((v) -> v and v.length > 0)
  if b.extras and typeof b.extras.forEach is 'function'
    b.extras.forEach((val) -> if val then parts.push(val))
  if parts.length > 0 then parts.join('/') else 'default'

# ── relation / workflow context of a test ────────────────────────────────────

names = (arr) ->
  (if Array.isArray(arr) then arr else []).map((x) -> if typeof x is 'string' then x else x?.name).filter(Boolean)

scalarInfo = (v) ->
  vals = if Array.isArray(v) then v else [v]
  vals = vals.filter((x) -> x? and typeof x isnt 'object')
  if vals.length is 0 then null else (if Array.isArray(v) then vals.map((x) -> cut(x, 200)) else cut(vals[0], 200))

# Relations of a test: the TestRelation record, with the per run test.info on top (same merge as get_relation_fields)
mergeRelation = (rel, info) ->
  rel  ?= {}
  info ?= {}
  customs = Object.assign({}, rel.customs or {})
  Object.keys(info).forEach((k) ->
    unless RESERVED_INFO_KEYS[k]
      v = scalarInfo(info[k])
      if v isnt null then customs[k] = v
  )
  pick = (key) -> Array.from(new Set(names(info[key]).concat(names(rel[key]))))
  {
    file:       info.file or rel.file or null
    path:       info.path or rel.path or null
    tags:       pick('tags')
    components: pick('components')
    teams:      pick('teams')
    customs:    customs
  }

# Group filters (Settings → Relations, e.g. "Owner") of a lane: [{ name, type, groups: { group: [values] } }]
loadGroupFilters = (productRegex, typeRegex) ->
  new Promise((resolve) ->
    Setting.findOne({ product: productRegex, type: typeRegex }).select('relations_filter').lean().exec((err, doc) ->
      resolve(if err or not doc then [] else GroupFilter.normalizeGroupFilters(doc.relations_filter))
    )
  )

# quarantine scope without its empty fields
compactScope = (scope) ->
  out = {}
  Object.keys(scope or {}).forEach((k) -> if scope[k] then out[k] = scope[k])
  out

userNames = (ids) ->
  new Promise((resolve) ->
    clean = Array.from(new Set(ids.filter(Boolean).map((i) -> i.toString())))
    if clean.length is 0 then return resolve({})
    User.find({ _id: { $in: clean } }).select('username displayname').lean().exec((err, users) ->
      if err then return resolve({})
      map = {}
      users.forEach((u) -> map[u._id.toString()] = u.displayname or u.username)
      resolve(map)
    )
  )

# Issue tracker URL of the System setting (Settings → issue tracking), '' when not set
loadIssueTrackingUrl = ->
  new Promise((resolve) ->
    SystemSetting.findOne({ name: 'SYSTEM_SETTING' }).select('issue_tracking').lean().exec((err, setting) ->
      resolve(if err then '' else (setting?.issue_tracking?.url or ''))
    )
  )

# Relations + quarantine + assignment + investigated state of test uids in one lane.
# `infoByUid` is test.info of the run being shown. Resolves { uid: { relations, quarantine, assignment, investigated } }.
# Quarantine is matched on uid + lane only (not on the quarantine scope), assignment and investigated on uid + lane.
enrichUids = (uids, productRegex, typeRegex, infoByUid = {}) ->
  uids = Array.from(new Set(uids.filter(Boolean)))
  if uids.length is 0 then return Promise.resolve({})
  laneQ = { uid: { $in: uids }, product: productRegex, type: typeRegex }
  find = (model, q, select, sort) ->
    new Promise((resolve) ->
      cursor = model.find(q).select(select)
      if sort then cursor = cursor.sort(sort)
      cursor.lean().exec((err, docs) -> resolve(if err then [] else docs))
    )
  Promise.all([
    find(TestRelation, laneQ, 'uid file path tags components teams customs')
    find(QuarantinedTest, Object.assign({}, laneQ, { is_active: true }), 'uid rule_name quarantined_at is_exempt cycle scope', { quarantined_at: -1 })
    find(Assignment, laneQ, 'uid state username assigned_by_username assign_at comments', { assign_at: -1 })
    find(InvestigatedTest, laneQ, 'uid caused_by create_at is_auto_triaged auto_triage_source_uid auto_triage_match_type tracking failure.error_message comments user', { create_at: -1 })
    loadGroupFilters(productRegex, typeRegex)
    loadIssueTrackingUrl()
  ]).then(([relations, quarantined, assignments, investigated, groupFilters, issueTrackingUrl]) ->
    firstBy = (docs) ->
      map = {}
      docs.forEach((d) -> map[d.uid] ?= d)
      map
    relMap = firstBy(relations)
    qMap   = firstBy(quarantined)
    aMap   = firstBy(assignments)
    iMap   = firstBy(investigated)
    userNames(Object.keys(iMap).map((u) -> iMap[u].user)).then((users) ->
      out = {}
      uids.forEach((uid) ->
        q = qMap[uid]
        a = aMap[uid]
        i = iMap[uid]
        rel = mergeRelation(relMap[uid], infoByUid[uid])
        out[uid] =
          relations: rel
          groups: GroupFilter.resolveGroups(groupFilters, rel)
          quarantine: if q then { rule_name: q.rule_name or null, quarantined_at: q.quarantined_at, is_exempt: q.is_exempt or false, cycle: q.cycle, scope: compactScope(q.scope) } else null
          assignment: if a then { state: a.state, username: a.username or null, assigned_by: a.assigned_by_username or null, assign_at: a.assign_at, comments_count: (a.comments or []).filter((c) -> not c.isDeleted).length } else null
          investigated: if i then { caused_by: i.caused_by, investigated_at: i.create_at, investigated_by: users[i.user?.toString()] or null, is_auto_triaged: i.is_auto_triaged or false, tracking: i.tracking or null, tracking_url: TrackingUrl.trackingUrl(issueTrackingUrl, i.tracking), recorded_error: cut(i.failure?.error_message, 200), auto_triage_match_type: i.auto_triage_match_type or null, auto_triage_source_uid: i.auto_triage_source_uid or null, comments_count: (i.comments or []).filter((c) -> not c.isDeleted).length } else null
      )
      out
    )
  )

# ── tools ────────────────────────────────────────────────────────────────────

register = (server, h) ->
  { ciExact, ciContains } = h

  sortedStatusRuns = (runs) -> runs.sort((a, b) -> new Date(b.start_time) - new Date(a.start_time))

  # failure summary -----------------------------------------------------------
  server.tool('get_failure_summary',
    'Answer "what failed today / this week on <lane>, and which parts are affected" in one call. Looks at every build of a lane (preset OR product+type with optional filters) inside a time window, takes each test\'s final status per build (reruns win), and returns the tests that failed, grouped by group_by: error_message (default), component, team, tag, file, lane, custom (with custom_key), or group_filter (with group_filter, a Settings group filter such as "Owner", see get_relation_fields). Each test says whether it is still failing in its newest run inside the window, the first build in the window it failed in (first_failed_build; failing_since_window_start true means it already failed in the oldest build of the window, so the real start is older: widen the window; oldest_build_in_window names that build) and its groups ({ "Owner": ["Team A"] }, an empty list means unowned). Pass group_filter + group to keep only tests of one group, e.g. one owner. Error messages are cut (300 characters per test, 200 for the group key); max_message_chars keeps more, and compact drops file, tags, components and custom fields to shrink a big answer. Each test has test_url (opens it in the launch of its latest failing run). Without a window it looks at the last 24 hours. A test with several components/teams/tags is listed under each. Use get_tests with a build_id for the complete list of one build, and get_test_detail for one test.',
    Object.assign({}, laneSchema, timeSchema, {
      group_by:        z.enum(['error_message', 'component', 'team', 'tag', 'file', 'lane', 'custom', 'group_filter']).optional().default('error_message')
      custom_key:      z.string().optional().describe('Custom relation key (from get_relation_fields) when group_by is custom')
      group_filter:    z.string().optional().describe('Name of a Settings group filter (group_filters in get_relation_fields), e.g. "Owner". Needed when group_by is group_filter, or together with group.')
      group:           z.string().optional().describe('With group_filter: only tests that belong to this group of the filter (e.g. one owner)')
      component:       z.string().optional().describe('Only tests whose component contains this text')
      relation_team:   z.string().optional().describe('Only tests whose relation team contains this text (the lane filter team is the build team)')
      tag:             z.string().optional().describe('Only tests with a tag containing this text')
      only_still_failing: z.boolean().optional().default(false).describe('Hide tests that failed earlier in the window but pass in their newest run')
      max_builds:      z.number().int().min(1).max(200).optional().default(100)
      max_groups:      z.number().int().min(1).max(100).optional().default(20)
      tests_per_group: z.number().int().min(1).max(50).optional().default(10)
      compact: z.boolean().optional().default(false).describe('true = leave out file, tags, components and custom fields of each test (a much smaller response; groups, teams and the error stay)')
      max_message_chars: z.number().int().min(50).max(5000).optional().describe('How many characters of each error message to keep (and to group error_message groups by). Default 300 per test and 200 for the group key; raise it when the cause is far into a long message.')
    }),
    (args) ->
      range = timeRange(args)
      if not range.since and not range.before
        range.since = new Date(Date.now() - 24 * 60 * 60 * 1000)
      groupBy = args.group_by or 'error_message'
      if groupBy is 'custom' and not args.custom_key
        throw new Error('custom_key is required when group_by is custom')
      if groupBy is 'group_filter' and not args.group_filter
        throw new Error('group_filter is required when group_by is group_filter')
      if args.group and not args.group_filter
        throw new Error('group needs group_filter (the filter the group belongs to)')
      frontendUrl = ''
      laneQuery(args, h).then((query) ->
        h.getFrontendUrl().then((u) ->
          frontendUrl = u
          query
        )
      ).then((query) ->
        applyTime(query, range)
        new Promise((resolve, reject) ->
          Build.find(query).sort({ start_time: -1 }).limit(args.max_builds)
            .select('_id build product type start_time team browser device platform platform_version stage extras').lean()
            .exec((err, builds) -> if err then reject(err) else resolve(builds))
        ).then((builds) ->
          base =
            window: describeRange(range)
            builds_considered: builds.length
            builds_truncated: builds.length is args.max_builds
          if builds.length is 0
            return reply(Object.assign(base, { total_failing_tests: 0, still_failing_tests: 0, groups: [], note: 'No builds started in this window for this lane.' }))
          buildMap = {}
          builds.forEach((b) -> buildMap[b._id.toString()] = { label: laneLabel(b), number: b.build, start_time: b.start_time })
          buildIds = builds.map((b) -> b._id)
          buildDocById = {}
          builds.forEach((b) -> buildDocById[b._id.toString()] = b)
          oldestBuildNumber = Math.min(builds.map((b) -> b.build)...)
          base.oldest_build_in_window = oldestBuildNumber
          new Promise((resolve, reject) ->
            Test.aggregate([
              { $match: { build: { $in: buildIds } } }
              { $sort: { is_rerun: -1, start_time: -1 } }
              { $group: {
                _id: { build: '$build', uid: '$uid' }
                status: { $first: '$status' }
                name: { $first: '$name' }
                error: { $first: '$failure.error_message' }
                start_time: { $first: '$start_time' }
                file: { $first: '$info.file' }
                tags: { $first: '$info.tags' }
                components: { $first: '$info.components' }
                teams: { $first: '$info.teams' }
              }}
              { $sort: { start_time: 1 } }
              { $group: {
                _id: '$_id.uid'
                name: { $last: '$name' }
                latest_status: { $last: '$status' }
                runs: { $sum: 1 }
                failed_builds: { $sum: failCond('$status', 1, 0) }
                failed_build_ids: { $push: failCond('$status', '$_id.build', null) }
                last_failed_at: { $max: failCond('$status', '$start_time', null) }
                error: { $max: failCond('$status', '$error', null) }
                file: { $last: '$file' }
                tags: { $last: '$tags' }
                components: { $last: '$components' }
                teams: { $last: '$teams' }
              }}
              { $match: { failed_builds: { $gt: 0 } } }
              { $limit: 5000 }
            ]).exec((err, rows) -> if err then reject(err) else resolve(rows))
          ).then((rows) ->
            uids = rows.map((r) -> r._id)
            groupFilters = []
            new Promise((resolve) ->
              TestRelation.find({ uid: { $in: uids }, product: builds[0].product and ciExact(builds[0].product), type: builds[0].type and ciExact(builds[0].type) })
                .select('uid file path tags components teams customs').lean()
                .exec((err, rels) ->
                  map = {}
                  unless err then rels.forEach((r) -> map[r.uid] ?= r)
                  loadGroupFilters(ciExact(builds[0].product), ciExact(builds[0].type)).then((filters) ->
                    groupFilters = filters
                    resolve(map)
                  )
                )
            ).then((relMap) ->
              tests = rows.map((r) ->
                info = { file: r.file, tags: r.tags, components: r.components, teams: r.teams }
                rel = mergeRelation(relMap[r._id], info)
                failedIds = (r.failed_build_ids or []).filter(Boolean)
                lanes = Array.from(new Set(failedIds.map((id) -> buildMap[id.toString()]?.label).filter(Boolean)))
                firstFailed = if failedIds.length then buildMap[failedIds[0].toString()] else null
                lastFailedBuild = if failedIds.length then buildDocById[failedIds[failedIds.length - 1].toString()] else null
                {
                  uid: r._id
                  name: r.name
                  still_failing: r.latest_status in FAIL_STATUSES
                  latest_status: r.latest_status
                  failed_in_builds: r.failed_builds
                  ran_in_builds: r.runs
                  first_failed_build: firstFailed?.number or null
                  first_failed_at: firstFailed?.start_time or null
                  failing_since_window_start: Boolean(firstFailed and firstFailed.number is oldestBuildNumber)
                  test_url: if lastFailedBuild then h.testInLaneUrl(h.buildLaunchUrl(frontendUrl, lastFailedBuild), r.name) else h.testUrl(frontendUrl, r._id)
                  last_failed_at: r.last_failed_at
                  lanes: lanes
                  error_message: cut(r.error, args.max_message_chars or 300)
                  file: rel.file
                  tags: rel.tags
                  components: rel.components
                  teams: rel.teams
                  customs: rel.customs
                  groups: GroupFilter.resolveGroups(groupFilters, rel)
                }
              )
              groupFilter = null
              if args.group_filter
                groupFilter = GroupFilter.findFilter(groupFilters, args.group_filter)
                unless groupFilter
                  throw new Error("Group filter '#{args.group_filter}' not found for this lane. Available: #{groupFilters.map((f) -> f.name).join(', ') or '(none)'}")
              if args.group
                g = GroupFilter.findGroup(groupFilters, args.group_filter, args.group)
                if g.error then throw new Error(g.error)
                tests = tests.filter((t) -> (t.groups[g.filter_name] or []).indexOf(g.group_name) >= 0)
              if args.only_still_failing then tests = tests.filter((t) -> t.still_failing)
              has = (list, text) -> list.some((x) -> ciContains(text).test(x))
              if args.component     then tests = tests.filter((t) -> has(t.components, args.component))
              if args.relation_team then tests = tests.filter((t) -> has(t.teams, args.relation_team))
              if args.tag           then tests = tests.filter((t) -> has(t.tags, args.tag))

              keysOf = (t) ->
                switch groupBy
                  when 'component' then t.components
                  when 'team'      then t.teams
                  when 'tag'       then t.tags
                  when 'file'      then (if t.file then [t.file] else [])
                  when 'lane'      then t.lanes
                  when 'group_filter' then (t.groups[groupFilter.name] or [])
                  when 'custom'
                    v = t.customs[args.custom_key]
                    if v? then (if Array.isArray(v) then v.map(String) else [String(v)]) else []
                  else (if t.error_message then [t.error_message.replace(/\s+/g, ' ').substring(0, args.max_message_chars or 200)] else [])
              groups = {}
              tests.forEach((t) ->
                keys = keysOf(t)
                if keys.length is 0 then keys = [if groupBy is 'error_message' then '(no error message)' else '(none)']
                keys.forEach((k) -> (groups[k] ?= []).push(t))
              )
              list = Object.keys(groups).map((k) ->
                members = groups[k].sort((a, b) -> (b.still_failing - a.still_failing) or (b.failed_in_builds - a.failed_in_builds))
                {
                  key: k
                  test_count: members.length
                  still_failing_count: members.filter((t) -> t.still_failing).length
                  tests: members.slice(0, args.tests_per_group).map((t) ->
                    item = Object.assign({}, t)
                    if args.compact
                      delete item.file
                      delete item.tags
                      delete item.components
                      delete item.customs
                    if groupBy is 'error_message' then delete item.error_message
                    item
                  )
                  tests_truncated: members.length > args.tests_per_group
                }
              ).sort((a, b) -> b.test_count - a.test_count)
              reply(Object.assign(base,
                group_by: groupBy
                total_failing_tests: tests.length
                still_failing_tests: tests.filter((t) -> t.still_failing).length
                tests_truncated_at_5000: rows.length is 5000
                total_groups: list.length
                groups_truncated: list.length > args.max_groups
                groups: list.slice(0, args.max_groups)
              ))
            )
          )
        )
      )
  )

  # one test: detail + history ------------------------------------------------
  server.tool('get_test_detail',
    'Everything about one test (by uid) in a lane: latest run with full failure (error, stack trace, failure token), relations (file, path, tags, components, teams, custom fields), quarantine / assignment / investigated state, Auto-Heal status, and run history over the last N builds with a flakiness summary (pass/fail counts, status flips, current failure streak). Get the uid from get_tests, get_new_failures or get_failure_summary. Give a preset OR product+type (more filters narrow the history to one lane). Steps (setup/body/teardown) are only included when include_steps is true.',
    Object.assign({}, laneSchema, {
      uid:          z.string()
      build_id:     z.string().optional().describe('Show the run in this build instead of the newest one')
      history_runs: z.number().int().min(1).max(30).optional().default(10).describe('How many builds of history to include')
      include_steps: z.boolean().optional().default(false)
    }),
    (args) ->
      laneQuery(args, h).then((query) ->
        unless query.product and query.type then throw new Error('product and type (or a preset) are required')
        recentBuilds = Build.find(query).sort({ start_time: -1 }).limit(args.history_runs)
          .select('_id build start_time team browser device platform platform_version stage extras').lean().exec()
        recentBuilds.then((builds) ->
          bMap = {}
          builds.forEach((b) -> bMap[b._id.toString()] = b)
          detailSelect = 'uid name status is_rerun build version start_time end_time failure info' + (if args.include_steps then ' setup body teardown' else '')
          historyP = Test.find({ uid: args.uid, build: { $in: builds.map((b) -> b._id) } })
            .select('uid name status is_rerun build start_time failure.error_message').lean().exec()
          detailQuery = if args.build_id then { uid: args.uid, build: args.build_id } else null
          detailP = if detailQuery then Test.find(detailQuery).sort({ is_rerun: -1, start_time: -1 }).limit(1).select(detailSelect).lean().exec() else Promise.resolve(null)
          Promise.all([historyP, detailP]).then(([runsRaw, detailDocs]) ->
            # one entry per build: the final status (reruns win)
            byBuild = {}
            sortedStatusRuns(runsRaw.slice()).forEach((t) ->
              key = t.build.toString()
              if not byBuild[key] or (t.is_rerun and not byBuild[key].is_rerun) then byBuild[key] = t
            )
            history = Object.keys(byBuild).map((key) ->
              t = byBuild[key]
              b = bMap[key]
              {
                build_id: key
                build_number: b?.build
                lane: if b then laneLabel(b) else null
                status: t.status
                start_time: t.start_time
                error_message: cut(t.failure?.error_message, 200)
              }
            ).sort((a, b) -> new Date(b.start_time) - new Date(a.start_time))
            if history.length is 0 and not (detailDocs and detailDocs.length)
              return reply({ uid: args.uid, found: false, note: 'No run of this test in the last ' + builds.length + ' builds of this lane. Try a larger history_runs or another lane.' })
            failed = history.filter((r) -> r.status in FAIL_STATUSES).length
            passed = history.filter((r) -> r.status in PASS_STATUSES).length
            flips = 0
            family = (s) -> if s in FAIL_STATUSES then 'fail' else if s in PASS_STATUSES then 'pass' else null
            ordered = history.map((r) -> family(r.status)).filter(Boolean)
            for i in [1...ordered.length]
              if ordered[i] isnt ordered[i - 1] then flips++
            streak = 0
            for r in history
              if r.status in FAIL_STATUSES then streak++ else break
            summary = { runs: history.length, passed: passed, failed: failed, status_flips: flips, current_failure_streak: streak, flaky: flips >= 2 }
            detailFor = if detailDocs and detailDocs.length then Promise.resolve(detailDocs[0]) else
              newestKey = history[0]?.build_id
              Test.find({ uid: args.uid, build: newestKey }).sort({ is_rerun: -1, start_time: -1 }).limit(1).select(detailSelect).lean().exec().then((d) -> d[0])
            detailFor.then((t) ->
              unless t then return reply({ uid: args.uid, found: false, history: history, history_summary: summary })
              infoMap = {}
              infoMap[t.uid] = t.info
              Promise.all([
                enrichUids([t.uid], query.product, query.type, infoMap)
                McpHeal.healForTests([t], query.product, query.type)
                Build.findById(t.build).select('build team browser device platform platform_version stage extras start_time').lean().exec()
                Assignment.find({ uid: t.uid, product: query.product, type: query.type }).sort({ assign_at: -1 }).limit(1).select('comments').lean().exec()
              ]).then(([ctx, heals, build, asg]) ->
                c = ctx[t.uid] or {}
                comments = (asg[0]?.comments or []).filter((x) -> not x.isDeleted).slice(-5).map((x) -> { user: x.user, time: x.time, message: cut(x.message, 300) })
                out =
                  uid: t.uid
                  name: t.name
                  status: t.status
                  is_rerun: t.is_rerun or false
                  version: t.version or null
                  start_time: t.start_time
                  end_time: t.end_time
                  build: if build then { id: t.build.toString(), number: build.build, lane: laneLabel(build), start_time: build.start_time } else null
                  failure:
                    error_message: t.failure?.error_message or null
                    stack_trace: cut(t.failure?.stack_trace, 8000)
                    token: t.failure?.token or null
                  relations: c.relations
                  quarantine: c.quarantine
                  assignment: if c.assignment then Object.assign({}, c.assignment, { recent_comments: comments }) else null
                  investigated: c.investigated
                  history_summary: summary
                  history: history
                Object.assign(out, heals[0])
                Object.assign(out, stepsBlock(t)) if args.include_steps
                reply(out)
              )
            )
          )
        )
      )
  )

  # quarantine ----------------------------------------------------------------
  server.tool('get_quarantined_tests',
    'List tests quarantined in a lane (product + type, or a preset): the rule that quarantined them, when, the fail count that triggered it, the quarantine cycle, and whether the test is exempt. Use it to explain why a failing test is being ignored or to see what is currently quarantined. By default only active quarantines; set active_only false to include resolved ones (kept 90 days). A call returns at most limit (max 200) tests, newest first; total_matching is the full number and offset pages through it. The name filter (name or uid contains the text) looks at every record of the lane, not only the page.',
    {
      preset:      z.string().optional()
      product:     z.string().optional()
      type:        z.string().optional()
      active_only: z.boolean().optional().default(true)
      name:        z.string().optional().describe('Only tests whose name or uid contains this text')
      limit:       z.number().int().min(1).max(200).optional().default(100)
      offset:      z.number().int().min(0).optional().default(0).describe('Skip this many tests (newest first). Page through a long list with limit + offset until offset reaches total_matching.')
    },
    (args) ->
      laneQuery(args, h).then((query) ->
        unless query.product and query.type then throw new Error('product and type (or a preset) are required')
        q = { product: query.product, type: query.type }
        if args.active_only then q.is_active = true
        # a name filter needs the names first, so it reads every record (up to 5000) and pages afterwards
        new Promise((resolve, reject) ->
          cursor = QuarantinedTest.find(q).sort({ quarantined_at: -1 })
            .select('uid rule_name triggered_mode quarantined_at fail_snapshot build_snapshot is_active is_exempt resolved_at cycle scope').lean()
          cursor = if args.name then cursor.limit(5000) else cursor.skip(args.offset).limit(args.limit)
          cursor.exec((err, docs) -> if err then reject(err) else resolve(docs))
        ).then((docs) ->
          countP = if args.name then Promise.resolve(null) else new Promise((resolve) -> QuarantinedTest.countDocuments(q).exec((err, n) -> resolve(if err then null else n)))
          countP.then((count) -> { docs: docs, count: count })
        ).then(({ docs, count }) ->
          # test names come from the newest builds of the lane
          Build.find({ product: q.product, type: q.type }).sort({ start_time: -1 }).limit(5).select('_id').lean().exec().then((builds) ->
            nameP = if docs.length is 0 or builds.length is 0 then Promise.resolve([]) else
              Test.find({ build: { $in: builds.map((b) -> b._id) }, uid: { $in: docs.map((d) -> d.uid) } }).sort({ start_time: -1 }).select('uid name').lean().exec()
            nameP.then((tests) ->
              nameMap = {}
              tests.forEach((t) -> nameMap[t.uid] ?= t.name)
              items = docs.map((d) ->
                uid: d.uid
                name: nameMap[d.uid] or null
                is_active: d.is_active
                is_exempt: d.is_exempt or false
                rule_name: d.rule_name or null
                triggered_mode: d.triggered_mode or null
                quarantined_at: d.quarantined_at
                resolved_at: d.resolved_at or null
                cycle: d.cycle
                fail_snapshot: d.fail_snapshot
                build_snapshot: d.build_snapshot
                scope: compactScope(d.scope)
              )
              totalMatching = count
              if args.name
                items = items.filter((i) -> (i.name and ciContains(args.name).test(i.name)) or ciContains(args.name).test(i.uid))
                totalMatching = items.length
                items = items.slice(args.offset, args.offset + args.limit)
              reply({ total: items.length, total_matching: totalMatching, offset: args.offset, tests: items })
            )
          )
        )
      )
  )

  # assignments ---------------------------------------------------------------
  server.tool('get_assignments',
    'List test-failure assignments (who owns which failing test) for a lane. Filter by product, type, state (e.g. OPEN), username, or test uid. Newest first. Each item has the assignee, who assigned it, the failure it was opened for, the test link and the latest comments.',
    {
      product:  z.string().optional()
      type:     z.string().optional()
      state:    z.string().optional().describe('Assignment state, case-insensitive, e.g. OPEN')
      username: z.string().optional().describe('Assignee username (case-insensitive exact)')
      uid:      z.string().optional()
      since_days: z.number().int().min(1).max(365).optional()
      limit:    z.number().int().min(1).max(200).optional().default(50)
    },
    (args) ->
      q = {}
      if args.product  then q.product  = ciExact(args.product)
      if args.type     then q.type     = ciExact(args.type)
      if args.state    then q.state    = ciExact(args.state)
      if args.username then q.username = ciExact(args.username)
      if args.uid      then q.uid      = args.uid
      if args.since_days then q.assign_at = { $gte: new Date(Date.now() - args.since_days * 24 * 60 * 60 * 1000) }
      new Promise((resolve, reject) ->
        Assignment.find(q).sort({ assign_at: -1 }).limit(args.limit)
          .select('product type uid state username assigned_by_username assign_at failure test_url comments').lean()
          .exec((err, docs) -> if err then reject(err) else resolve(docs))
      ).then((docs) ->
        reply({
          total: docs.length
          assignments: docs.map((a) ->
            live = (a.comments or []).filter((c) -> not c.isDeleted)
            {
              uid: a.uid
              product: a.product
              type: a.type
              state: a.state
              username: a.username or null
              assigned_by: a.assigned_by_username or null
              assign_at: a.assign_at
              test_url: a.test_url or null
              error_message: cut(a.failure?.error_message, 300)
              comments_count: live.length
              recent_comments: live.slice(-3).map((c) -> { user: c.user, time: c.time, message: cut(c.message, 300) })
            }
          )
        })
      )
  )

  # investigated tests --------------------------------------------------------
  server.tool('get_investigated_tests',
    'List investigated (triaged) tests for a lane: the cause category (caused_by, e.g. Defect), who investigated, whether auto-triage did it, the tracking ticket (tracking, and tracking_url as a link when the issue tracker URL is set in the System settings), the failure it was recorded for and the latest comments. Use it to tell whether a failing test is already known. Filter by product, type, uid, caused_by, or days.',
    {
      product:   z.string().optional()
      type:      z.string().optional()
      uid:       z.string().optional()
      caused_by: z.string().optional().describe('Cause category, case-insensitive exact, e.g. Defect')
      auto_triaged: z.boolean().optional().describe('true = only auto-triaged, false = only manual')
      since_days: z.number().int().min(1).max(365).optional()
      limit:     z.number().int().min(1).max(200).optional().default(50)
    },
    (args) ->
      q = {}
      if args.product   then q.product   = ciExact(args.product)
      if args.type      then q.type      = ciExact(args.type)
      if args.uid       then q.uid       = args.uid
      if args.caused_by then q.caused_by = ciExact(args.caused_by)
      if args.auto_triaged is true  then q.is_auto_triaged = true
      if args.auto_triaged is false then q.is_auto_triaged = { $ne: true }
      if args.since_days then q.create_at = { $gte: new Date(Date.now() - args.since_days * 24 * 60 * 60 * 1000) }
      new Promise((resolve, reject) ->
        InvestigatedTest.find(q).sort({ create_at: -1 }).limit(args.limit)
          .select('product type uid user caused_by create_at tracking failure comments is_auto_triaged auto_triage_source_uid auto_triage_match_type').lean()
          .exec((err, docs) -> if err then reject(err) else resolve(docs))
      ).then((docs) ->
        Promise.all([userNames(docs.map((d) -> d.user)), loadIssueTrackingUrl()]).then(([users, issueTrackingUrl]) ->
          reply({
            total: docs.length
            investigated_tests: docs.map((d) ->
              live = (d.comments or []).filter((c) -> not c.isDeleted)
              {
                uid: d.uid
                product: d.product
                type: d.type
                caused_by: d.caused_by
                investigated_at: d.create_at
                investigated_by: users[d.user?.toString()] or null
                is_auto_triaged: d.is_auto_triaged or false
                auto_triage_source_uid: d.auto_triage_source_uid or null
                auto_triage_match_type: d.auto_triage_match_type or null
                tracking: d.tracking or null
                tracking_url: TrackingUrl.trackingUrl(issueTrackingUrl, d.tracking)
                error_message: cut(d.failure?.error_message, 300)
                comments_count: live.length
                recent_comments: live.slice(-3).map((c) -> { user: c.user, time: c.time, message: cut(c.message, 300) })
              }
            )
          })
        )
      )
  )

  # product / lane catalogue --------------------------------------------------
  server.tool('list_products',
    'List the products and build types that reported builds recently, with the build count, last run time and the teams / stages / platforms seen. Use it to discover valid product and type values for the other tools when the user has no preset. Newest first.',
    {
      search:     z.string().optional().describe('Only products whose name contains this text')
      since_days: z.number().int().min(1).max(365).optional().default(90)
      limit:      z.number().int().min(1).max(200).optional().default(100)
    },
    (args) ->
      match = { start_time: { $gte: new Date(Date.now() - args.since_days * 24 * 60 * 60 * 1000) } }
      if args.search then match.product = ciContains(args.search)
      new Promise((resolve, reject) ->
        Build.aggregate([
          { $match: match }
          { $group: {
            _id: { product: '$product', type: '$type' }
            builds: { $sum: 1 }
            last_run: { $max: '$start_time' }
            teams: { $addToSet: '$team' }
            stages: { $addToSet: '$stage' }
            platforms: { $addToSet: '$platform' }
          }}
          { $sort: { last_run: -1 } }
          { $limit: args.limit }
        ]).exec((err, rows) -> if err then reject(err) else resolve(rows))
      ).then((rows) ->
        clean = (arr) -> (arr or []).filter(Boolean).sort()
        reply({
          since_days: args.since_days
          total: rows.length
          products: rows.map((r) ->
            product: r._id.product
            type: r._id.type
            builds: r.builds
            last_run: r.last_run
            teams: clean(r.teams)
            stages: clean(r.stages)
            platforms: clean(r.platforms)
          )
        })
      )
  )

  # one build (launch) --------------------------------------------------------
  server.tool('get_build_detail',
    'Detail of one build (one lane of a cycle), the equivalent of opening a launch in the UI: lane info, duration, live pass/fail/skip counts (reruns win), and the failing tests grouped by error message with sample tests. Get build_id from list_builds or search_builds. Use get_tests for the full test list. `kept` says who kept the build and why (null when not kept): a kept build is never deleted by data retention or a purge. `tests_removed_at` is set when data retention has deleted the tests of this build (the build and its totals stay, so get_tests returns nothing and the failure groups are empty). `steps_removed_at` is set when retention took only the steps out of the tests of this build: the test rows, errors and history stay, but get_test_detail with include_steps has no steps for them.',
    {
      build_id:         z.string()
      max_groups:       z.number().int().min(1).max(50).optional().default(15)
      tests_per_group:  z.number().int().min(1).max(30).optional().default(5)
    },
    (args) ->
      Promise.all([
        h.getFrontendUrl()
        Build.findById(args.build_id).select('_id build version product type start_time end_time browser device platform platform_version team stage extras keep tests_removed_at steps_removed_at').lean().exec()
      ]).then(([frontendUrl, b]) ->
        unless b then throw new Error("Build '#{args.build_id}' not found")
        Promise.all([
          h.liveTestCounts([b._id])
          new Promise((resolve, reject) ->
            Test.aggregate([
              { $match: { build: b._id } }
              { $sort: { is_rerun: -1, start_time: -1 } }
              { $group: { _id: '$uid', status: { $first: '$status' }, name: { $first: '$name' }, error: { $first: '$failure.error_message' } } }
              { $match: { status: { $in: FAIL_STATUSES } } }
              { $group: { _id: '$error', count: { $sum: 1 }, tests: { $push: { uid: '$_id', name: '$name', status: '$status' } } } }
              { $sort: { count: -1 } }
            ]).exec((err, rows) -> if err then reject(err) else resolve(rows))
          )
        ]).then(([countMap, groups]) ->
          c = countMap[b._id.toString()] or { total: 0, pass: 0, fail: 0, skip: 0, warning: 0 }
          reply({
            id: b._id.toString()
            url: h.buildLaunchUrl(frontendUrl, b)
            build_number: b.build
            product: b.product or ''
            type: b.type or ''
            version: b.version or ''
            lane: laneLabel(b)
            team: b.team or ''
            browser: b.browser or ''
            device: b.device or ''
            platform: b.platform or ''
            platform_version: b.platform_version or ''
            stage: b.stage or ''
            start_time: b.start_time
            end_time: b.end_time or null
            kept: keptInfo(b)
            tests_removed_at: b.tests_removed_at or null
            steps_removed_at: b.steps_removed_at or null
            duration_seconds: if b.start_time and b.end_time then Math.round((new Date(b.end_time) - new Date(b.start_time)) / 1000) else null
            total: c.total
            pass: c.pass
            fail: c.fail
            skip: c.skip
            warning: c.warning
            pass_rate: if c.total > 0 then Math.round((c.pass / c.total) * 1000) / 10 else null
            failure_groups_total: groups.length
            failure_groups: groups.slice(0, args.max_groups).map((g) ->
              error_message: cut(g._id, 400) or '(no error message)'
              test_count: g.count
              tests: g.tests.slice(0, args.tests_per_group)
              tests_truncated: g.tests.length > args.tests_per_group
            )
          })
        )
      )
  )

# Who kept a build and why, or null: a kept build and its tests are never deleted by data retention or a purge.
# The steps of one test run for get_test_detail include_steps. Old tests may have none: data retention removes the steps
# first (Level 0), keeping the row, the error and the history, so the answer says so instead of returning empty text.
stepsBlock = (t) ->
  if t and (t.setup or t.body or t.teardown)
    steps:
      setup:    cut(JSON.stringify(t.setup), 8000)
      body:     cut(JSON.stringify(t.body), 12000)
      teardown: cut(JSON.stringify(t.teardown), 8000)
  else
    steps: null
    steps_note: 'No steps stored for this run: the test reported none, or data retention removed the steps of this old build (steps_removed_at on get_build_detail). The result, error and history are still here.'

keptInfo = (b) ->
  return null unless b?.keep?.at
  { by: b.keep.by_name or null, at: b.keep.at, note: b.keep.note or '' }

module.exports = { register, timeSchema, timeRange, applyTime, describeRange, enrichUids, mergeRelation, loadGroupFilters, keptInfo, stepsBlock }
