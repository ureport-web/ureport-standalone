# The assignment model needs the assignee's user id. API callers may send only the username, so look the id up.
# Calls back with no argument when the item is ready, or with an error message (string) when the username is unknown
# or the lookup fails. `Users` is the User model; tests pass a fake.
resolveAssignee = (item, callback, Users = require('../models/user')) ->
  if item.user or !item.username
    return callback()
  Users.findOne({ username: item.username }).select('_id').exec (err, found) ->
    if err
      return callback(err.message)
    unless found
      return callback("User not found: " + item.username)
    item.user = found._id
    callback()

module.exports = { resolveAssignee }
