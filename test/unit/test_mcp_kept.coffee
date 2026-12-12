chai   = require('chai')
should = chai.should()
McpRead = require('../../src/routes/mcp_read')

# The MCP shows a kept build the way the UI does: who, when, why. Not kept: null.
describe 'mcp keptInfo', ->

  it 'a kept build: who kept it, when and the note', ->
    at = new Date('2026-12-03T10:00:00Z')
    McpRead.keptInfo({ keep: { by: 'u1', by_name: 'ada', at: at, note: '2026.12 release candidate' } }).should.deep.equal { by: 'ada', at: at, note: '2026.12 release candidate' }

  it 'a missing name or note gives null and an empty note', ->
    at = new Date()
    McpRead.keptInfo({ keep: { at: at } }).should.deep.equal { by: null, at: at, note: '' }

  it 'a build that is not kept gives null, whatever else it has', ->
    should.equal McpRead.keptInfo({ build: 7 }), null
    should.equal McpRead.keptInfo({ keep: {} }), null
    should.equal McpRead.keptInfo({ keep: { by_name: 'ada' } }), null
    should.equal McpRead.keptInfo(null), null
    should.equal McpRead.keptInfo(undefined), null

# get_test_detail include_steps: the steps, or a note when data retention has removed them from an old build.
describe 'mcp stepsBlock', ->

  it 'a test with steps: the three parts as text, no note', ->
    r = McpRead.stepsBlock({ setup: [{ name: 'login' }], body: [{ name: 'click', detail: 'x' }], teardown: [] })
    r.steps.setup.should.contain 'login'
    r.steps.body.should.contain 'click'
    should.not.exist r.steps_note

  it 'a test whose steps were removed: steps null and a note that names data retention', ->
    r = McpRead.stepsBlock({ uid: 'a', name: 'n', status: 'FAIL' })
    should.equal r.steps, null
    r.steps_note.should.contain 'data retention'
    r.steps_note.should.contain 'steps_removed_at'

  it 'no test at all gives the same note, not a crash', ->
    should.equal McpRead.stepsBlock(null).steps, null

  it 'a long body is cut', ->
    r = McpRead.stepsBlock({ body: [{ detail: 'y'.repeat(20000) }] })
    r.steps.body.should.contain 'truncated'
