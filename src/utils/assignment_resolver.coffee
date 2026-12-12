# Closing assignments when the failure they were made for has been triaged.
#
# The Launches page already does this after a person triages (PUT /assignment/resolve/bulk). A triage that
# comes in through the API (POST /investigated_test, /investigated_test/multi) did not, so the assignment stayed
# open. This is the same rule on the server, so every manual triage behaves alike.
#
# An assignment is for one failure, not for the test in general, so it is closed only when the triage is for
# the same failure: the same token, or, with no token to compare, the same error message.

# Two failure objects ({ token, error_message }) describe the same failure. Missing or empty values never match.
sameFailure = (a, b) ->
  return false unless a and b
  if a.token and b.token
    return a.token is b.token
  if a.error_message and b.error_message
    return a.error_message is b.error_message
  false

# Closes the open assignments of the triaged tests that are for the same failure.
# `investigated` is one InvestigatedTest or a list. `Assignment` is passed in so the helper can be tested.
# Calls back with (err, resolvedCount); a caller that must not fail on this ignores err.
resolveAssignmentsForTriage = (Assignment, investigated, callback) ->
  docs = [].concat(investigated or []).filter (d) -> d and d.uid and d.product and d.type
  return callback(null, 0) unless docs.length

  conditions = docs.map (d) -> { product: d.product, type: d.type, uid: d.uid }
  Assignment.find({ state: 'OPEN', $or: conditions }).exec (err, open) ->
    return callback(err, 0) if err
    ids = []
    for a in (open or [])
      for d in docs when d.product is a.product and d.type is a.type and d.uid is a.uid
        if sameFailure(a.failure, d.failure)
          ids.push a._id
          break
    return callback(null, 0) unless ids.length

    Assignment.updateMany(
      { _id: { $in: ids }, state: 'OPEN' },
      { state: 'RESOLVED', resolved_at: new Date(), resolved_reason: 'triage' }
    ).exec (uErr, result) ->
      return callback(uErr, 0) if uErr
      callback(null, result?.nModified or result?.modifiedCount or 0)

module.exports = { sameFailure, resolveAssignmentsForTriage }
