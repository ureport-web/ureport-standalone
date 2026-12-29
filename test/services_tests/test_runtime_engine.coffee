semver = require 'semver'
chai = require 'chai'
expect = chai.expect
pkg = require '../../package.json'

# mongoose 5.13 ships mongodb driver 3.7, which parses connection strings with
# Node's legacy url.parse(). Node 23+ throws on the multi-host URI the driver
# builds from a mongodb+srv:// record ("URI malformed, cannot be parsed") —
# that is what crashed the Render deploy once it started using Node 26.
# The engine range is the guard: it must keep the runtime on Node 22.
describe 'runtime engine pin', ->
  it 'allows Node 22 and excludes Node 23+ so the mongodb driver can parse mongodb+srv URIs', ->
    range = pkg.engines?.node
    expect(range, 'package.json engines.node').to.be.a('string')
    expect(semver.satisfies('22.22.3', range), 'Node 22.22.3 is supported').to.equal true
    expect(semver.satisfies('26.15.1', range), 'Node 26 is excluded').to.equal false
    expect(semver.satisfies('23.0.0', range), 'Node 23 is excluded').to.equal false
