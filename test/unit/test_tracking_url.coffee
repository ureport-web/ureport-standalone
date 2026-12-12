chai   = require('chai')
should = chai.should()
{ normalizeBase, trackNumber, trackingUrl } = require('../../src/utils/tracking_url')

describe 'tracking_url.normalizeBase', ->

  it 'adds https:// and a trailing slash', ->
    normalizeBase('tracker.example.com/issues').should.equal 'https://tracker.example.com/issues/'

  it 'keeps http:// and an existing slash', ->
    normalizeBase('http://tracker.example.com/').should.equal 'http://tracker.example.com/'

  it 'returns empty for no URL', ->
    normalizeBase('').should.equal ''
    normalizeBase(undefined).should.equal ''

describe 'tracking_url.trackingUrl', ->

  it 'a ticket saved as a full link is the link, not glued behind the tracker url', ->
    trackingUrl('https://plusgrade.jira.com', { track_number: 'https://plusgrade.atlassian.net/browse/QVF-545' }).should.equal 'https://plusgrade.atlassian.net/browse/QVF-545'
    trackingUrl('', { track_number: 'http://x.example.com/T-1' }).should.equal 'http://x.example.com/T-1'

  it 'appends the ticket to a full base path', ->
    trackingUrl('https://git.example.com/org/repo/issues', { track_number: 42 }).should.equal 'https://git.example.com/org/repo/issues/42'

  it 'adds /browse/ for Jira cloud hosts', ->
    trackingUrl('team.atlassian.net', { track_number: 'PROJ-123' }).should.equal 'https://team.atlassian.net/browse/PROJ-123'

  it 'does not repeat /browse/', ->
    trackingUrl('https://team.atlassian.net/browse/', { track_number: 'PROJ-123' }).should.equal 'https://team.atlassian.net/browse/PROJ-123'

  it 'adds /issue/ for Linear and YouTrack hosts', ->
    trackingUrl('linear.app/team', { track_number: 'ENG-7' }).should.equal 'https://linear.app/team/issue/ENG-7'
    trackingUrl('youtrack.example.com', { track_number: 'AB-1' }).should.equal 'https://youtrack.example.com/issue/AB-1'

  it 'returns null without a ticket number or a tracker URL', ->
    should.equal trackingUrl('team.atlassian.net', {}), null
    should.equal trackingUrl('team.atlassian.net', null), null
    should.equal trackingUrl('', { track_number: 'PROJ-1' }), null

  it 'trims the ticket number', ->
    trackNumber({ track_number: ' PROJ-9 ' }).should.equal 'PROJ-9'
