{ z } = require('zod')
McpHeal = require('./mcp_heal')
InsightsService = require('../utils/insights_service')
{ getLicenseState } = require('../utils/license')
{ periodFromQuery, exceedsCommunityPeriod, COMMUNITY_MAX_PERIOD_DAYS } = require('../utils/insights_math')

# The Insights numbers of the UI as read-only tools. They call the same functions as the /api/insights routes
# (utils/insights_service), so the UI and an MCP client always agree. Nothing here changes data.

{ reply } = McpHeal

periodSchema =
  since:     z.string().optional().describe('Start of the period, ISO 8601, e.g. 2026-11-16T00:00:00-05:00 (a date without an offset is UTC). Default: 7 days before until.')
  until:     z.string().optional().describe('End of the period, ISO 8601. Default: now.')
  tz_offset: z.number().int().optional().describe('Viewer time zone in minutes as JavaScript getTimezoneOffset gives it (UTC minus local, e.g. 300 for New York in winter). Only the days of the series use it. Default 0 (UTC).')
laneSchema =
  product: z.string().optional().describe('Narrows everything except by_lane / byLane, which always lists every lane to compare. Exact product name.')
  type:    z.string().optional().describe('Narrows everything except byLane. Exact build type, e.g. UI or API.')
exactSchema =
  exact: z.boolean().optional().describe('true reads every build of the period instead of a sample of up to 3 builds per lane per day. Exact but slow: it can take about a minute on a large installation. Default false.')
groupSchema =
  group_by: z.enum(['team', 'component']).optional().describe('Adds byGroup: { by, rows: [{ group, current, inPeriod }] }, the 15 biggest teams or components (from the test relations; tests without a value are under "(none)"; a test with several values counts under each).')

checkDate = (label, value) ->
  if value and isNaN(new Date(value).getTime()) then throw new Error("#{label} is not a valid ISO 8601 date/time: #{value}")

# opts for the service from the tool arguments; a community licence may ask for 31 days at most, as in the UI
optionsOf = (args) ->
  checkDate 'since', args.since
  checkDate 'until', args.until
  period = periodFromQuery({ since: args.since, until: args.until })
  if exceedsCommunityPeriod(period.since, period.until) and getLicenseState().isCommunity
    throw new Error("Periods longer than #{COMMUNITY_MAX_PERIOD_DAYS} days need a Team plan or above")
  {
    since: period.since, until: period.until
    tzOffsetMin: if Number.isFinite(args.tz_offset) and Math.abs(args.tz_offset) <= 900 then args.tz_offset else 0
    product: args.product, type: args.type, groupBy: args.group_by, exact: args.exact is true
  }

run = (area, opts, withPeriod = true) ->
  new Promise((resolve, reject) ->
    InsightsService[area](opts, (err, result) -> if err then reject(err) else resolve(result))
  ).then((result) ->
    reply(if withPeriod then Object.assign({ period: { since: opts.since, until: opts.until } }, result) else result)
  )

register = (server) ->
  server.tool('get_insights_quarantine',
    'Quarantine insights for a period, the same numbers as the Insights page. activeNow = tests in quarantine now (whatever the period); entered / left = stays that started / ended inside the period; net = entered - left (positive: the quarantine is growing); leftBy = how the ended stays ended (auto, manual, exempt); timeInQuarantine = median / p90 milliseconds of stays that ended (left) and of those still going (active); byRule = rules that quarantined most; ruleEffectiveness = per rule, of the stays it released how many came back (returnRate reads low for a very recent period); repeatOffenders = tests in quarantine now that were quarantined before; longest / repeat = the lists to act on (uid, product, type, rule, ageMs); byLane = every lane to compare; series = entered / left per day or week. Pass group_by team or component for byGroup. Default period: the last 7 days. truncated = true when a read stopped at the 50000-row limit, so the numbers cover only part of the data (it is not an error); it is false otherwise.',
    Object.assign({}, periodSchema, laneSchema, groupSchema),
    (args) -> run('quarantine', optionsOf(args))
  )

  server.tool('get_insights_triage',
    'Triage (investigated tests) insights for a period. This is a SNAPSHOT plus a creation count, not a resolution time: a triage row has a creation date and no end, so there is no "time to triage" and nothing says when one ended. onRecord = triage rows that exist now; triaged = rows created in the period; auto / autoRate = how many of those were auto-triaged; ticketRate = share with a tracking ticket; byMethod = manual or how auto-triage matched (token, exact, stack); byCause = most used cause categories; byUser = people who triaged by hand; expired / provisional = auto-triages past / still inside their TTL; expiring = the provisional ones that stop applying soonest. Pass group_by team or component for byGroup. Default period: the last 7 days. truncated = true when a read stopped at the 50000-row limit, so the numbers cover only part of the data (it is not an error); it is false otherwise.',
    Object.assign({}, periodSchema, laneSchema, groupSchema),
    (args) -> run('triage', optionsOf(args))
  )

  server.tool('get_insights_assignment',
    'Assignment insights for a period. This is a SNAPSHOT, never a time to resolve: an assignment has the day it was made and a state but no date for when it was closed. openNow = open assignments now; assigned = assignments made in the period, of which resolved (the test was triaged) and unassigned (someone took it off); ageBuckets / overWeek / oldestMs = how long open work has waited (age since it was assigned, not time to resolve); byAssignee = open workload per person; byLane = every lane; longest = open assignments waiting longest (uid, assignee, ageMs). Pass group_by team or component for byGroup (current = open now, inPeriod = assigned). Default period: the last 7 days. truncated = true when a read stopped at the 50000-row limit, so the numbers cover only part of the data (it is not an error); it is false otherwise.',
    Object.assign({}, periodSchema, laneSchema, groupSchema),
    (args) -> run('assignment', optionsOf(args))
  )

  server.tool('get_insights_overlap',
    'Overlap insights: tests that several workflows hold at the same moment (in quarantine, with an open assignment, with a triage in effect). A snapshot of now: it has no period. tests = distinct tests in at least one area; inTwoOrMore = held by two or more; crowded = the tests in the most areas (uid, areas); byLane = every lane. Use it to spot work that is being duplicated or forgotten. truncated = true when a read stopped at the 50000-row limit, so the numbers cover only part of the data (it is not an error); it is false otherwise.',
    laneSchema,
    (args) -> run('overlap', { product: args.product, type: args.type }, false)
  )

  server.tool('get_insights_speed',
    'Speed insights for a period: how long tests take (end_time - start_time of PASS / FAIL / RERUN_PASS runs that are not reruns, in builds that are not archived; runs without both times or with a duration of 0 or less are ignored). medianMs / p90Ms are over all measured runs. Durations are grouped in 5% steps in the database, so every duration, median, p90 and ratio is APPROXIMATE (within about 5%), not exact; the 1.5x / 1 second / 3 runs rule itself is unchanged. bySpeed counts tests by their median duration (fast / medium / slow; API lanes, and any type not naming UI, WEB or BROWSER: under 1s / up to 3s / over 3s; UI lanes: under 30s / up to 60s / over 60s). regressions (and slowerCount, the full count) = tests whose median in this period is at least 1.5x and at least 1 second more than in the period of equal length before it, with 3+ runs in each: these are "got slower", with baselineMs, currentMs, ratio. slowest = tests with the highest median. A run belongs to the day and period in which the run itself started (not its build), in the viewer time zone. series = runs and median / p90 per day or week. byLane = every lane. SAMPLED by default: the figures come from up to 3 builds per lane per day (sampled true; buildsRead of buildsInPeriod), so counts describe that sample; pass exact true to read every build, which can take about a minute on a large installation. Default period: the last 7 days. truncated = true when the period has more than 20000 builds, so even with exact true the numbers cover only part of it; it is false otherwise.',
    Object.assign({}, periodSchema, laneSchema, exactSchema),
    (args) -> run('speed', optionsOf(args))
  )

  server.tool('get_insights_flaky',
    'Flaky test candidates for a period: tests that keep switching between pass and fail. A flip is a change PASS <-> FAIL between two consecutive runs of the same test (uid in a product and type, ordered by build start time). A candidate has 5+ runs, 2+ flips, at least one failure and a fail rate under 90% (so a test that always fails is not listed). flipRate = flips / (runs - 1). testsConsidered = tests with 5+ runs, flakyCount = the full number of candidates, candidates = the 50 with most flips. quarantined = true when the test is in quarantine now (still listed, so you can tell which flaky tests nobody has handled). Each candidate also has retryRecovered: the number of builds where the test failed its first attempt and passed on a retry (those builds are green, so the first-attempt figures above show a fail). recoveredByRetry lists tests with 2 or more such builds that are not candidates, for example a test that fails its first attempt in every build and always passes on retry (recoveredCount = the full number, at most 50 listed); each has uid, name, product, type, retryRecovered and quarantined. Retries are the rerun results of a build (is_rerun true); a person overriding a result to pass is not a retry. The Jest reporter rebuilds the failed attempts from the attempt count Jest gives, with no time or error for them unless Jest logs it. SAMPLED by default: the figures come from up to 3 builds per lane per day (sampled true; buildsRead of buildsInPeriod), so counts describe that sample; pass exact true to read every build, which can take about a minute on a large installation. Flips are counted over the sampled builds, so a flip between unsampled builds can be missed. Default period: the last 7 days. truncated = true when the period has more than 20000 builds, so even with exact true the numbers cover only part of it; it is false otherwise.',
    Object.assign({}, periodSchema, laneSchema, exactSchema),
    (args) -> run('flaky', optionsOf(args))
  )

  server.tool('get_insights_ai_accuracy',
    'How the AI root cause analysis compares with what people recorded as the cause. Counts AI analyses made in the period (analyses) and those where a person gave a cause (withHumanCause). grid = counts of AI category (root_cause_category) against the human cause text; the human cause is FREE TEXT, so there is deliberately no single "accuracy" or match percentage: read the grid and judge which pairs mean the same. categories / humanCauses are the top 10 each, the rest are folded into "(other)"; an analysis with no category is "(none)". byCategory and byLane give the totals. Needs the auto-triage licence feature. Default period: the last 7 days. truncated = true when a read stopped at the 50000-row limit, so the numbers cover only part of the data (it is not an error); it is false otherwise.',
    Object.assign({}, periodSchema, laneSchema),
    (args) ->
      unless 'auto-triage' in (getLicenseState().features or [])
        throw new Error("This feature requires a licence that includes 'auto-triage'")
      run('aiAccuracy', optionsOf(args))
  )

module.exports = { register }
