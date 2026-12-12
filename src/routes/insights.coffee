# Insights: counts and timings over a period, one endpoint per area. Reads only. The reading and counting is
# in utils/insights_service, which the MCP tools use too.
express = require('express')
router = express.Router()
{ limitInsightsPeriod, requireFeature } = require('../utils/route_guards')
{ tzOffsetFromQuery } = require('../utils/insights_math')
InsightsService = require('../utils/insights_service')

optionsOf = (req) ->
  {
    since: req.insightsPeriod.since
    until: req.insightsPeriod.until
    tzOffsetMin: tzOffsetFromQuery(req.query)
    product: req.query.product
    type: req.query.type
    groupBy: req.query.group_by
    exact: req.query.exact is 'true'
  }

# A route for an area that has a period: since / until are ISO dates, default the week before now. A community
# licence may ask for 31 days at most. product / type narrow everything except `byLane`, which always lists
# every lane to compare.
periodRoute = (path, area, guards = []) ->
  router.get path, [limitInsightsPeriod].concat(guards), (req, res, next) ->
    InsightsService[area] optionsOf(req), (err, result) ->
      return next err if err
      res.json Object.assign({ period: { since: req.insightsPeriod.since, until: req.insightsPeriod.until } }, result)

# GET /quarantine?since&until&tz_offset&product&type&group_by
periodRoute '/quarantine', 'quarantine'
# GET /triage: counts what was created in the period and what is on record now
periodRoute '/triage', 'triage'
# GET /assignment: what was assigned in the period, what is open now and for how long, never time to resolve
periodRoute '/assignment', 'assignment'
# GET /speed: test durations, and the tests that got slower than the period before
periodRoute '/speed', 'speed'
# GET /flaky: tests that switch between pass and fail
periodRoute '/flaky', 'flaky'
# GET /ai-accuracy: AI root cause category against the cause a person gave
periodRoute '/ai-accuracy', 'aiAccuracy', [requireFeature('auto-triage')]

# GET /overlap?product&type
# Tests that several workflows hold at once: in quarantine, with an open assignment, with a triage in effect.
# A snapshot of now, so there is no period and no licence limit on one.
router.get '/overlap', (req, res, next) ->
  InsightsService.overlap { product: req.query.product, type: req.query.type }, (err, result) ->
    return next err if err
    res.json result

module.exports = router
