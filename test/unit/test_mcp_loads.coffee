chai   = require('chai')
should = chai.should()

# The MCP route files are big and nothing else loads them in the unit tests: a typo (a bad indent in a field list) would
# only show when the server starts. Loading them here makes it show in the test run.
describe 'mcp route files compile and load', ->
  for name in ['mcp', 'mcp_read', 'mcp_heal', 'mcp_insights']
    do (name) ->
      it "#{name}.coffee loads", ->
        should.exist require("../../src/routes/#{name}")
