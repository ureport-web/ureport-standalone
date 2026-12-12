# Counts tests per team or component for the quarantine, triage and assignment insights. Pure: the service
# reads the relations, this maps and counts.
#
# TestRelation.teams and .components are Mixed. What the reporters send is a list of { name } objects (the
# same way get_relation_fields reads them with `teams.name`), but a list of plain strings, a single { name }
# object or a single string all occur, so every one of them is read. A test with several values is counted
# under each of them.

NO_GROUP = '(none)'
GROUP_BY = ['team', 'component']
FIELD_OF = { team: 'teams', component: 'components' }

isValidGroupBy = (kind) -> kind in GROUP_BY

# The names in one relation value, trimmed and without repeats
groupNamesOf = (value) ->
  items = if Array.isArray(value) then value else if value? then [value] else []
  out = []
  seen = {}
  for item in items
    name = if typeof item is 'string' then item else if item and typeof item is 'object' then item.name else null
    name = String(name).trim() if name? and typeof name isnt 'object'
    continue unless name
    continue if seen[name]
    seen[name] = true
    out.push name
  out

relationKey = (r) -> "#{r.product or ''}\u0000#{r.type or ''}\u0000#{r.uid or ''}"

# relations  TestRelation rows (uid product type teams components)
# -> { "<product>\0<type>\0<uid>": relation }
indexRelations = (relations) ->
  map = {}
  map[relationKey(r)] = r for r in (relations or [])
  map

# currentRows  the rows that count as "now" (active quarantines, triages on record, open assignments)
# periodRows   the rows that count in the period (entered, triaged, assigned)
# relMap       from indexRelations
# by           'team' | 'component'
# opts         { limit } default 15
# -> { by, rows: [{ group, current, inPeriod }] }, most first; a test without a value is under '(none)'
computeByGroup = (currentRows, periodRows, relMap, kind, opts = {}) ->
  limit = opts.limit or 15
  field = FIELD_OF[kind]
  groups = {}
  slot = (name) -> groups[name] ?= { group: name, current: 0, inPeriod: 0 }
  count = (rows, prop) ->
    for r in rows
      names = groupNamesOf(relMap[relationKey(r)]?[field])
      names = [NO_GROUP] unless names.length
      slot(n)[prop]++ for n in names
  count(currentRows, 'current')
  count(periodRows, 'inPeriod')
  rows = (g for k, g of groups)
  # most first; the placeholder goes after a real name on a tie
  isPlaceholder = (name) -> if name is NO_GROUP then 1 else 0
  rows.sort (a, b) -> ((b.current + b.inPeriod) - (a.current + a.inPeriod)) or (isPlaceholder(a.group) - isPlaceholder(b.group)) or a.group.localeCompare(b.group)
  { by: kind, rows: rows.slice(0, limit) }

module.exports = { computeByGroup, groupNamesOf, indexRelations, relationKey, isValidGroupBy, GROUP_BY, NO_GROUP }
