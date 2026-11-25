chai   = require('chai')
should = chai.should()
{ normalizeGroupFilters, describeGroupFilters, resolveGroups, findGroup, findFilter } = require('../../src/utils/group_filter')

# Settings → group filters such as "Owner", exposed through the MCP.
raw = [
  { name: 'Squad', type: 'teams', isGroup: false, itemList: [] }
  {
    name: 'Owner', type: 'components', isGroup: true
    itemList: [
      { id: 'checkout', name: 'checkout', category: 'Team A' }
      { id: 'payments', name: 'payments', category: 'Team A' }
      { id: 'search', name: 'search', category: 'Team B' }
    ]
  }
  { name: 'Region owner', type: 'Region', isGroup: true, itemList: [{ id: 'EU', name: 'EU', category: 'Emea' }] }
]

describe 'group_filter.normalizeGroupFilters', ->

  it 'keeps only group filters and builds the value lists per group', ->
    filters = normalizeGroupFilters(raw)
    filters.map((f) -> f.name).should.deep.equal ['Owner', 'Region owner']
    filters[0].groups.should.deep.equal { 'Team A': ['checkout', 'payments'], 'Team B': ['search'] }

  it 'copes with a missing or malformed setting', ->
    normalizeGroupFilters(undefined).should.deep.equal []
    normalizeGroupFilters([null, { isGroup: true, name: 'x' }]).should.deep.equal []

describe 'group_filter.describeGroupFilters', ->

  it 'lists the groups with their values', ->
    describeGroupFilters(normalizeGroupFilters(raw))[0].should.deep.equal
      name: 'Owner'
      type: 'components'
      groups: [{ name: 'Team A', values: ['checkout', 'payments'] }, { name: 'Team B', values: ['search'] }]

describe 'group_filter.resolveGroups', ->
  filters = normalizeGroupFilters(raw)

  it 'maps a test component to its group, case-insensitively', ->
    resolveGroups(filters, { components: ['Checkout'] })['Owner'].should.deep.equal ['Team A']

  it 'returns an empty list when no value is mapped', ->
    resolveGroups(filters, { components: ['unknown'] })['Owner'].should.deep.equal []
    resolveGroups(filters, {})['Owner'].should.deep.equal []

  it 'a test in components of two groups belongs to both', ->
    resolveGroups(filters, { components: ['checkout', 'search'] })['Owner'].should.deep.equal ['Team A', 'Team B']

  it 'reads custom keys for a filter on a custom field', ->
    resolveGroups(filters, { customs: { Region: 'EU' } })['Region owner'].should.deep.equal ['Emea']
    resolveGroups(filters, { customs: { Region: ['EU', 'US'] } })['Region owner'].should.deep.equal ['Emea']

describe 'group_filter.findGroup / findFilter', ->
  filters = normalizeGroupFilters(raw)

  it 'finds a group by case-insensitive names', ->
    g = findGroup(filters, 'oWNER', 'team b')
    g.filter_name.should.equal 'Owner'
    g.group_name.should.equal 'Team B'
    g.type.should.equal 'components'
    g.values.should.deep.equal ['search']

  it 'explains what is available when the filter or group is unknown', ->
    findGroup(filters, 'nope', 'x').error.should.match /Available: Owner, Region owner/
    findGroup(filters, 'Owner', 'x').error.should.match /Available: Team A, Team B/

  it 'findFilter returns null for an unknown name', ->
    should.not.exist findFilter(filters, 'nope')
    findFilter(filters, 'owner').name.should.equal 'Owner'
