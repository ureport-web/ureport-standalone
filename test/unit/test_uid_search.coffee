chai = require('chai')
chai.should()
{ uidSearchQuery } = require('../../src/utils/uid_search')

UID = 'WY-687-seating_service/test_dsb_seatmap/test_get_v1[true-687]'
matches = (query, uid) -> new RegExp(query.$regex, query.$options).test(uid)

describe 'uidSearchQuery', ->
  it 'finds a pasted uid that holds regex characters', ->
    matches(uidSearchQuery(UID), UID).should.equal true
    matches(uidSearchQuery('test_get_v1[true-687]'), UID).should.equal true

  it 'still takes a pattern', ->
    matches(uidSearchQuery('seating.*687'), UID).should.equal true

  it 'does not throw on an invalid pattern, and reads it as text', ->
    matches(uidSearchQuery('v1[true'), UID).should.equal true
    matches(uidSearchQuery('(oops'), UID).should.equal false

  it 'is case-insensitive and does not match other uids', ->
    matches(uidSearchQuery('wy-687'), UID).should.equal true
    matches(uidSearchQuery(UID), 'other test').should.equal false
