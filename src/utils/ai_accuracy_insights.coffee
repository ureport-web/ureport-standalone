# How the AI root cause category compares with what people said the cause was. Pure: the service reads, this counts.
#
# An analysis row: { product, type, category, human }  category is AiAnalysis.result.root_cause_category and
# human is AiAnalysis.human_caused_by, which is free text. So this lays the two side by side as a grid and never
# works out a single "match" percentage: "Environment Issue" and "env flake" are the same thing to a person and
# different strings to a program.

NO_CATEGORY = '(none)'
OTHER = '(other)'
TOP = 10

clean = (v) -> if v? and typeof v isnt 'object' then String(v).trim() else ''
laneKey = (r) -> "#{r.product or ''}\u0000#{r.type or ''}"

# The top `limit` values by count, from a { name: count } map (a tie goes to the name that sorts first)
topNames = (counts, limit) ->
  list = ({ name: k, count: v } for k, v of counts)
  list.sort (a, b) -> (b.count - a.count) or a.name.localeCompare(b.name)
  list.slice(0, limit).map (x) -> x.name

# docs  analysis rows. opts { since, until, product, type } are applied by the service on created_at, so only
# product and type matter here; they narrow everything except `byLane`.
computeAiAccuracyInsights = (docs, opts = {}) ->
  inLane = (r) -> (not opts.product or r.product is opts.product) and (not opts.type or r.type is opts.type)
  rows = docs.filter inLane

  # human spellings grouped without case or surrounding spaces; the first spelling seen is the one shown
  display = {}
  humanOf = (r) ->
    h = clean(r.human)
    return null unless h
    display[h.toLowerCase()] ?= h
  categoryOf = (r) -> clean(r.category) or NO_CATEGORY

  catCounts = {}
  humanCounts = {}
  for r in rows
    c = categoryOf(r)
    catCounts[c] = (catCounts[c] or 0) + 1
    h = humanOf(r)
    humanCounts[h] = (humanCounts[h] or 0) + 1 if h

  topCats = topNames(catCounts, TOP)
  topHumans = topNames(humanCounts, TOP)
  catSet = {}
  catSet[c] = true for c in topCats
  humanSet = {}
  humanSet[h] = true for h in topHumans
  foldCat = (c) -> if catSet[c] then c else OTHER
  foldHuman = (h) -> if humanSet[h] then h else OTHER

  grid = {}
  byCat = {}
  withHuman = 0
  for r in rows
    c = foldCat(categoryOf(r))
    h = humanOf(r)
    slot = (byCat[c] ?= { category: c, analyses: 0, withHumanCause: 0 })
    slot.analyses++
    continue unless h
    withHuman++
    slot.withHumanCause++
    hh = foldHuman(h)
    cell = "#{c}\u0000#{hh}"
    grid[cell] ?= { category: c, human: hh, count: 0 }
    grid[cell].count++

  categories = topCats.slice()
  categories.push OTHER if byCat[OTHER]
  humanCauses = topHumans.slice()
  humanCauses.push OTHER if (v for k, v of grid when v.human is OTHER).length
  order = (list) -> (name) -> list.indexOf(name)
  gridList = (v for k, v of grid)
  gridList.sort (a, b) -> (order(categories)(a.category) - order(categories)(b.category)) or (order(humanCauses)(a.human) - order(humanCauses)(b.human))
  byCategory = (byCat[c] for c in categories when byCat[c])

  # every lane, whatever the filter
  lanes = {}
  for r in docs
    l = (lanes[laneKey(r)] ?= { product: r.product or '', type: r.type or '', analyses: 0, withHumanCause: 0 })
    l.analyses++
    l.withHumanCause++ if clean(r.human)
  byLane = (v for k, v of lanes)
  byLane.sort (a, b) -> (b.analyses - a.analyses) or a.product.localeCompare(b.product) or a.type.localeCompare(b.type)

  {
    analyses: rows.length
    withHumanCause: withHuman
    categories: categories
    humanCauses: humanCauses
    grid: gridList
    byCategory: byCategory
    byLane: byLane
  }

module.exports = { computeAiAccuracyInsights }
