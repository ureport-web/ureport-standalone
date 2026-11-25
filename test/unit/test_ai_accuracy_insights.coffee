chai = require('chai')
chai.should()
{ computeAiAccuracyInsights } = require('../../src/utils/ai_accuracy_insights')

a = (category, human, extra = {}) -> Object.assign({ product: 'shop', type: 'ui', category: category, human: human }, extra)
cell = (r, category, human) -> (r.grid.filter (g) -> g.category is category and g.human is human)[0]?.count

describe 'ai accuracy insights', ->

  it 'counts analyses, those with a human cause, and lays category against cause in a grid', ->
    r = computeAiAccuracyInsights([a('Code Defect', 'bug'), a('Code Defect', 'bug'), a('Code Defect', 'env'), a('Environment Issue', undefined), a('Environment Issue', '  ')])
    [r.analyses, r.withHumanCause].should.eql [5, 3]
    r.categories.should.eql ['Code Defect', 'Environment Issue']
    r.humanCauses.should.eql ['bug', 'env']
    r.grid.should.eql [{ category: 'Code Defect', human: 'bug', count: 2 }, { category: 'Code Defect', human: 'env', count: 1 }]
    r.byCategory.should.eql [{ category: 'Code Defect', analyses: 3, withHumanCause: 3 }, { category: 'Environment Issue', analyses: 2, withHumanCause: 0 }]

  it 'groups human causes without case or surrounding spaces and shows the first spelling', ->
    r = computeAiAccuracyInsights([a('X', 'Flaky Network'), a('X', ' flaky network '), a('X', 'FLAKY NETWORK')])
    r.humanCauses.should.eql ['Flaky Network']
    cell(r, 'X', 'Flaky Network').should.equal 3

  it 'counts a row with no category under (none), a non-text category too', ->
    r = computeAiAccuracyInsights([a(undefined, 'x'), a('', 'x'), a({ weird: 1 }, 'x')])
    r.categories.should.eql ['(none)']
    r.byCategory[0].analyses.should.equal 3

  it 'keeps the ten top categories and folds the rest into (other), in the grid and byCategory too', ->
    rows = []
    for i in [1..12]
      rows.push a("cat#{i}", 'h') for n in [1..(20 - i)]
    r = computeAiAccuracyInsights(rows)
    r.categories.length.should.equal 11
    r.categories[10].should.equal '(other)'
    cell(r, '(other)', 'h').should.equal (20 - 11) + (20 - 12)
    r.byCategory[10].should.eql { category: '(other)', analyses: 17, withHumanCause: 17 }
    r.grid.reduce(((s, g) -> s + g.count), 0).should.equal r.withHumanCause

  it 'folds human causes past the top ten into (other) and lists it', ->
    rows = []
    for i in [1..12]
      rows.push a('X', "cause#{i}") for n in [1..(20 - i)]
    r = computeAiAccuracyInsights(rows)
    r.humanCauses.length.should.equal 11
    r.humanCauses[10].should.equal '(other)'
    cell(r, 'X', '(other)').should.equal 17

  it 'does not add (other) when nothing was folded', ->
    computeAiAccuracyInsights([a('X', 'h')]).categories.should.eql ['X']

  it 'narrows by product and type but keeps every lane in byLane', ->
    r = computeAiAccuracyInsights([a('X', 'h'), a('X', undefined, { product: 'travel' })], { product: 'shop' })
    r.analyses.should.equal 1
    r.byLane.should.eql [{ product: 'shop', type: 'ui', analyses: 1, withHumanCause: 1 }, { product: 'travel', type: 'ui', analyses: 1, withHumanCause: 0 }]

  it 'is empty for no analyses and never reports a match rate', ->
    r = computeAiAccuracyInsights([])
    r.should.eql { analyses: 0, withHumanCause: 0, categories: [], humanCauses: [], grid: [], byCategory: [], byLane: [] }
