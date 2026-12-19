chai = require('chai')
should = chai.should()

McpRead = require('../../src/routes/mcp_read')
McpHeal = require('../../src/routes/mcp_heal')
McpInsights = require('../../src/routes/mcp_insights')

# The tool names are a contract with installed MCP clients (CLAUDE.md), so a rename
# or a missing description must show up here, not when a client calls the tool.
# Registration itself does no database work, so a capture object is enough.
capture = ->
  tools = {}
  server =
    tool: (name, description, schema, handler) ->
      tools[name] = { description, schema, handler }
      return
  { tools, server }

noop = (v) -> v

readHelpers =
  ciExact: noop
  ciPrefix: noop
  ciContains: noop
  resolvePreset: -> null
  liveTestCounts: -> []
  getFrontendUrl: -> 'http://localhost:8080'
  buildLaunchUrl: -> ''
  testUrl: -> ''
  testInLaneUrl: -> ''

registered = {}

describe 'MCP tool contracts', ->

  before ->
    read = capture()
    McpRead.register(read.server, readHelpers)
    registered.read = read.tools

    heal = capture()
    McpHeal.register(heal.server, { ciExact: noop })
    registered.heal = heal.tools

    insights = capture()
    McpInsights.register(insights.server)
    registered.insights = insights.tools

  it 'keeps the read tool names callers already use', ->
    Object.keys(registered.read).sort().should.deep.equal [
      'get_assignments'
      'get_build_detail'
      'get_failure_summary'
      'get_investigated_tests'
      'get_quarantined_tests'
      'get_test_detail'
      'list_products'
    ]

  it 'keeps the heal tool names callers already use', ->
    Object.keys(registered.heal).sort().should.deep.equal [
      'get_heal_exclusions'
      'get_heal_signal'
      'get_heal_signals'
      'get_heal_summary'
    ]

  it 'keeps the insights tool names callers already use', ->
    Object.keys(registered.insights).sort().should.deep.equal [
      'get_insights_ai_accuracy'
      'get_insights_assignment'
      'get_insights_flaky'
      'get_insights_overlap'
      'get_insights_quarantine'
      'get_insights_speed'
      'get_insights_triage'
    ]

  it 'gives every tool a description for the model to read', ->
    for group, tools of registered
      for name, tool of tools
        tool.description.should.be.a 'string', "#{group}.#{name} description"
        tool.description.length.should.be.above 50, "#{group}.#{name} description is too short"
        tool.handler.should.be.a 'function', "#{group}.#{name} handler"

  it 'gives every tool a non-empty input schema', ->
    for group, tools of registered
      for name, tool of tools
        schema = tool.schema
        schema.should.be.an 'object', "#{group}.#{name} schema"
        Object.keys(schema).length.should.be.above 0, "#{group}.#{name} schema is empty"

  it 'uses snake_case names and never registers the same name twice', ->
    names = []
    for group, tools of registered
      for name, tool of tools
        name.should.match /^[a-z][a-z0-9_]*$/, "#{group}.#{name} is not snake_case"
        names.push name
    names.length.should.equal names.filter((n, i) -> names.indexOf(n) == i).length

  it 'keeps include_steps on get_test_detail (callers pass it to fetch steps)', ->
    Object.keys(registered.read.get_test_detail.schema).should.include 'include_steps'

  it 'keeps the lane filters on get_failure_summary', ->
    Object.keys(registered.read.get_failure_summary.schema).should.include 'product'
    Object.keys(registered.read.get_failure_summary.schema).should.include 'type'
