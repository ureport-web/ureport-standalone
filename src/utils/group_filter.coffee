# Group filters from Settings → Relations (e.g. "Owner"): a named mapping of raw relation values
# (components / teams / tags / a custom key) to groups. Stored in Setting.relations_filter as
# { name, type, isGroup: true, itemList: [{ id, name, category }] }, category being the group name.
# Pure helpers, no database access.

# Keeps only group filters and reshapes them to { name, type, groups: { groupName: [values] } }
normalizeGroupFilters = (raw) ->
  (if Array.isArray(raw) then raw else [])
    .filter((f) -> f and f.isGroup is true and f.name and Array.isArray(f.itemList))
    .map((f) ->
      groups = {}
      f.itemList.forEach((item) ->
        value = item and (item.name or item.id)
        if item and item.category and value then (groups[item.category] ?= []).push(String(value))
      )
      { name: f.name, type: f.type or 'components', groups: groups }
    )

# Public shape for get_relation_fields: groups as a list
describeGroupFilters = (filters) ->
  filters.map((f) ->
    name: f.name
    type: f.type
    groups: Object.keys(f.groups).map((g) -> { name: g, values: f.groups[g] })
  )

# Values a test has for a filter's type. rel is { components, teams, tags, customs } (mergeRelation output)
valuesForType = (rel, type) ->
  rel ?= {}
  switch type
    when 'components' then rel.components or []
    when 'teams'      then rel.teams or []
    when 'tags'       then rel.tags or []
    else
      v = rel.customs?[type]
      if v? then (if Array.isArray(v) then v.map(String) else [String(v)]) else []

# { filterName: [group names the test belongs to] } for every filter; an empty list means no group matched
resolveGroups = (filters, rel) ->
  out = {}
  filters.forEach((f) ->
    have = valuesForType(rel, f.type).map((v) -> String(v).toLowerCase())
    out[f.name] = Object.keys(f.groups).filter((g) ->
      f.groups[g].some((v) -> have.indexOf(String(v).toLowerCase()) >= 0)
    )
  )
  out

# Case-insensitive lookup of one group. Returns { filter_name, group_name, type, values } or { error }
findGroup = (filters, filterName, groupName) ->
  f = filters.filter((x) -> x.name.toLowerCase() is String(filterName).toLowerCase())[0]
  unless f
    names = filters.map((x) -> x.name)
    return { error: "Group filter '#{filterName}' not found for this lane. Available: #{if names.length then names.join(', ') else '(none)'}" }
  g = Object.keys(f.groups).filter((k) -> k.toLowerCase() is String(groupName).toLowerCase())[0]
  unless g
    return { error: "Group '#{groupName}' not found in '#{f.name}'. Available: #{Object.keys(f.groups).join(', ')}" }
  { filter_name: f.name, group_name: g, type: f.type, values: f.groups[g] }

# Case-insensitive lookup of a filter by name
findFilter = (filters, filterName) ->
  filters.filter((x) -> x.name.toLowerCase() is String(filterName).toLowerCase())[0] or null

module.exports = { normalizeGroupFilters, describeGroupFilters, resolveGroups, findGroup, findFilter }
