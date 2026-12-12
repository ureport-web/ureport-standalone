# A uid search box takes a pasted uid, which holds regex characters ([true-687], parentheses), and a typed pattern
# that may be invalid: match the text literally, and as a pattern too when it is a valid one.
escapeRegex = (text) -> text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')

uidSearchQuery = (text) ->
  literal = escapeRegex(text)
  try
    new RegExp(text)
    { $regex: "(#{literal})|(#{text})", $options: 'i' }
  catch e
    { $regex: literal, $options: 'i' }

module.exports = { uidSearchQuery, escapeRegex }
