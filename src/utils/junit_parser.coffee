# JUnit XML -> UReport test rows. Pure: no database, no HTTP.
#
#   parseJunit(files, { uidTemplate, importTime }) ->
#     { tests: [...], invalid: n, duplicate_uids: [{uid, count}] }  or  { error: 'file 2 is not valid JUnit XML: ...' }
#
# `files` is a list of XML strings (one build can take several files). The caller adds the
# `build` id to each row and saves them.
{ XMLParser, XMLValidator } = require('fast-xml-parser')

DEFAULT_TEMPLATE = '{classname}.{name}'
PLACEHOLDERS = ['name', 'classname', 'suite']

MAX_MESSAGE = 2000
MAX_STACK = 20000
MAX_INFO = 10000
MAX_UID = 500

# Names that can repeat inside their parent, so the parser always gives arrays for them.
ARRAY_TAGS = ['testsuite', 'testcase', 'failure', 'error', 'skipped', 'flakyFailure', 'flakyError',
  'rerunFailure', 'rerunError', 'property', 'system-out', 'system-err']

parser = new XMLParser({
  ignoreAttributes: false
  attributeNamePrefix: '@_'
  textNodeName: '#text'
  parseAttributeValue: false
  parseTagValue: false
  trimValues: true
  # decode numeric references such as &#10; (pytest writes newlines in message attributes that way)
  htmlEntities: true
  isArray: (name) -> ARRAY_TAGS.indexOf(name) >= 0
})

SEVERITY = { PASS: 1, SKIP: 2, FAIL: 3 }
# The status a row counts for when ranking duplicates: the rerun prefix does not matter.
baseStatus = (status) -> status.replace(/^RERUN_/, '')

truncate = (s, max) ->
  return s if s.length <= max
  s.substring(0, max) + '... [truncated]'

# Text of an element: a plain string, or an object with attributes and a '#text' node.
textOf = (el) ->
  return '' if el is undefined or el is null
  return el if typeof el is 'string'
  return String(el) if typeof el is 'number'
  if typeof el is 'object' and el['#text'] isnt undefined then String(el['#text']) else ''

attrOf = (el, name) ->
  return '' unless el and typeof el is 'object'
  v = el['@_' + name]
  if v is undefined or v is null then '' else String(v)

listOf = (el, name) ->
  v = el[name]
  if v is undefined or v is null then [] else if Array.isArray(v) then v else [v]

# Returns an error message when the template is not usable, otherwise null.
validateTemplate = (template) ->
  found = template.match(/\{[^{}]*\}/g) or []
  return 'uid_template must contain at least one of {name}, {classname}, {suite}' if found.length == 0
  for token in found
    if PLACEHOLDERS.indexOf(token.slice(1, -1)) < 0
      return "uid_template has an unknown placeholder #{token}; use {name}, {classname} or {suite}"
  null

# .NET (JunitXml.TestLogger) and Jest (jest-junit) put the class name inside `name` as well.
# With the default template that would double it ("NS.Class.NS.Class.Method"), so use `name` alone.
repeatsClassname = (name, classname) ->
  return false unless classname
  name == classname or name.indexOf(classname + '.') == 0 or name.indexOf(classname + ' ') == 0

applyTemplate = (template, parts) ->
  if template == DEFAULT_TEMPLATE and repeatsClassname(parts.name, parts.classname)
    return parts.name
  uid = template.replace /\{([^{}]*)\}/g, (m, key) -> parts[key] or ''
  # An empty {classname} must not leave a leading dot ("." + name).
  uid.replace(/^[.\s]+/, '').trim()

describeFailure = (el) ->
  text = textOf(el).trim()
  message = attrOf(el, 'message')
  if not message
    message = text.split('\n')[0] or attrOf(el, 'type')
  out = { error_message: truncate(message, MAX_MESSAGE) }
  out.stack_trace = truncate(text, MAX_STACK) if text
  out

# The attempts of one <testcase>, in order. Surefire writes the failed attempts of a test that
# later passed as flakyFailure/flakyError, and the reruns of a test that kept failing as
# rerunFailure/rerunError after the plain failure/error.
attemptsOf = (tc) ->
  flaky = listOf(tc, 'flakyFailure').concat(listOf(tc, 'flakyError'))
  if flaky.length > 0
    rows = [{ status: 'FAIL', is_rerun: false, failure: describeFailure(flaky[0]) }]
    for el in flaky.slice(1)
      rows.push { status: 'RERUN_FAIL', is_rerun: true, failure: describeFailure(el) }
    rows.push { status: 'RERUN_PASS', is_rerun: true }
    return rows

  problem = listOf(tc, 'failure')[0] or listOf(tc, 'error')[0]
  if problem isnt undefined
    rows = [{ status: 'FAIL', is_rerun: false, failure: describeFailure(problem) }]
    for el in listOf(tc, 'rerunFailure').concat(listOf(tc, 'rerunError'))
      rows.push { status: 'RERUN_FAIL', is_rerun: true, failure: describeFailure(el) }
    return rows

  if listOf(tc, 'skipped').length > 0
    return [{ status: 'SKIP', is_rerun: false }]
  [{ status: 'PASS', is_rerun: false }]

infoOf = (tc, classname, suiteName) ->
  info = {}
  info.classname = classname if classname
  info.suite = suiteName if suiteName
  out = listOf(tc, 'system-out').map(textOf).join('\n').trim()
  err = listOf(tc, 'system-err').map(textOf).join('\n').trim()
  info.system_out = truncate(out, MAX_INFO) if out
  info.system_err = truncate(err, MAX_INFO) if err
  props = tc.properties
  if props and typeof props is 'object'
    map = {}
    for p in listOf(props, 'property')
      key = attrOf(p, 'name')
      map[key] = truncate(attrOf(p, 'value'), 500) if key
    info.properties = map if Object.keys(map).length > 0
  info

# Walk suites (they can nest) and list their test cases with the suite name and a start time.
collectCases = (suite, inheritedStart, importTime, out) ->
  return unless suite and typeof suite is 'object'
  stamp = Date.parse(attrOf(suite, 'timestamp'))
  start = if isNaN(stamp) then inheritedStart else stamp
  elapsed = 0
  for tc in listOf(suite, 'testcase')
    seconds = parseFloat(attrOf(tc, 'time'))
    seconds = 0 if isNaN(seconds) or seconds < 0
    out.push { tc: tc, suiteName: attrOf(suite, 'name'), start: (start or importTime) + elapsed, seconds: seconds }
    elapsed += Math.round(seconds * 1000)
  for child in listOf(suite, 'testsuite')
    collectCases(child, start, importTime, out)

# One file -> list of groups, one group per <testcase>: { uid, rows }. Returns { error } for bad XML.
parseFile = (xml, template, importTime) ->
  xml = xml.replace(/^﻿/, '')
  # JUnit files never carry a DOCTYPE. Refusing it rules out entity bombs and external entities.
  if /<!DOCTYPE|<!ENTITY/i.test(xml)
    return { error: 'a DOCTYPE or ENTITY declaration is not allowed' }
  valid = XMLValidator.validate(xml)
  if valid isnt true
    return { error: "#{valid.err.msg} (line #{valid.err.line})" }

  doc = parser.parse(xml)
  suites = null
  if doc.testsuites isnt undefined
    suites = if doc.testsuites and typeof doc.testsuites is 'object' then listOf(doc.testsuites, 'testsuite') else []
  else if doc.testsuite isnt undefined
    suites = doc.testsuite
  else
    return { error: 'the root element must be <testsuites> or <testsuite>' }

  cases = []
  for suite in suites
    collectCases(suite, null, importTime, cases)

  groups = []
  invalid = 0
  for c in cases
    name = attrOf(c.tc, 'name').trim()
    classname = attrOf(c.tc, 'classname').trim()
    uid = if name then truncate(applyTemplate(template, { name: name, classname: classname, suite: c.suiteName }), MAX_UID) else ''
    if not name or not uid
      invalid += 1
      continue
    rows = attemptsOf(c.tc).map (a, i) ->
      startMs = c.start + i
      row = { uid: uid, name: name, status: a.status, is_rerun: a.is_rerun, start_time: new Date(startMs), end_time: new Date(startMs + Math.round(c.seconds * 1000)) }
      row.failure = a.failure if a.failure
      row.info = infoOf(c.tc, classname, c.suiteName) if i == 0
      row
    groups.push { uid: uid, rows: rows, start: c.start }
  { groups: groups, invalid: invalid }

parseJunit = (files, options = {}) ->
  template = options.uidTemplate or DEFAULT_TEMPLATE
  bad = validateTemplate(template)
  return { error: bad } if bad
  importTime = options.importTime or Date.now()

  allGroups = []
  invalid = 0
  for xml, i in files
    r = parseFile(xml, template, importTime)
    return { error: "file #{i + 1} is not valid JUnit XML: #{r.error}" } if r.error
    allGroups = allGroups.concat(r.groups)
    invalid += r.invalid

  byUid = {}
  order = []
  for g in allGroups
    if not byUid[g.uid]
      byUid[g.uid] = []
      order.push g.uid
    byUid[g.uid].push g

  tests = []
  duplicates = []
  for uid in order
    groups = byUid[uid]
    if groups.length > 1
      duplicates.push { uid: uid, count: groups.length }
      # Not a retry. Close takes the last row per uid, so put the worst result last: a passing
      # test of the same name in another class must not hide a failing one.
      groups = groups.map((g, i) -> { g: g, i: i }).sort((a, b) ->
        sa = SEVERITY[baseStatus(a.g.rows[a.g.rows.length - 1].status)]
        sb = SEVERITY[baseStatus(b.g.rows[b.g.rows.length - 1].status)]
        if sa != sb then sa - sb else a.i - b.i
      ).map((x) -> x.g)
      base = Math.max.apply(null, groups.map((g) -> g.start))
      k = 0
      for g in groups
        for row in g.rows
          shift = base + k - row.start_time.getTime()
          row.start_time = new Date(row.start_time.getTime() + shift)
          row.end_time = new Date(row.end_time.getTime() + shift)
          k += 1
    for g in groups
      for row in g.rows
        tests.push row

  { tests: tests, invalid: invalid, duplicate_uids: duplicates }

module.exports = { parseJunit, validateTemplate, DEFAULT_TEMPLATE }
