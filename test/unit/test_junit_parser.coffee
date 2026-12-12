chai = require('chai')
chai.should()
{ parseJunit, validateTemplate } = require('../../src/utils/junit_parser')

suite = (body, attrs = 'name="s" timestamp="2024-01-01T10:00:00"') -> "<testsuite #{attrs}>#{body}</testsuite>"
wrap = (body) -> "<?xml version=\"1.0\"?><testsuites>#{body}</testsuites>"
statuses = (r) -> r.tests.map (t) -> "#{t.uid}:#{t.status}"

describe 'junit parser', ->

  describe 'shapes and mapping', ->
    it 'reads a bare <testsuite> root and a <testsuites> root', ->
      body = '<testcase classname="c.A" name="t1"/>'
      statuses(parseJunit([suite(body)])).should.eql ['c.A.t1:PASS']
      statuses(parseJunit([wrap(suite(body))])).should.eql ['c.A.t1:PASS']

    it 'reads nested suites and gives each case its own suite name', ->
      inner = suite('<testcase classname="c.B" name="in"/>', 'name="inner"')
      r = parseJunit([wrap(suite('<testcase classname="c.A" name="out"/>' + inner, 'name="outer"'))], { uidTemplate: '{suite} > {name}' })
      statuses(r).should.eql ['outer > out:PASS', 'inner > in:PASS']

    it 'maps pass, failure, error and skipped', ->
      r = parseJunit([suite('<testcase classname="c" name="p"/><testcase classname="c" name="f"><failure message="m">stack here</failure></testcase><testcase classname="c" name="e"><error message="boom" type="E">trace</error></testcase><testcase classname="c" name="s"><skipped/></testcase>')])
      statuses(r).should.eql ['c.p:PASS', 'c.f:FAIL', 'c.e:FAIL', 'c.s:SKIP']
      r.tests[1].failure.should.eql { error_message: 'm', stack_trace: 'stack here' }
      r.tests[2].failure.error_message.should.equal 'boom'

    it 'uses the first line of the text when there is no message attribute', ->
      r = parseJunit([suite('<testcase classname="c" name="f"><failure>first line\nsecond line</failure></testcase>')])
      r.tests[0].failure.error_message.should.equal 'first line'
      r.tests[0].failure.stack_trace.should.equal 'first line\nsecond line'

    it 'decodes XML entities and CDATA', ->
      r = parseJunit([suite('<testcase classname="c" name="a &lt; b"><failure message="x &amp; y">t</failure><system-out><![CDATA[<raw> out]]></system-out></testcase>')])
      r.tests[0].name.should.equal 'a < b'
      r.tests[0].failure.error_message.should.equal 'x & y'
      r.tests[0].info.system_out.should.equal '<raw> out'

    it 'decodes numeric character references, as pytest writes newlines in message attributes', ->
      r = parseJunit([suite('<testcase classname="c" name="t"><failure message="AssertionError: differ&#10;assert 1 == 2&#10;  &#x3C; here">line1&#10;line2</failure></testcase>')])
      r.tests[0].failure.error_message.should.equal 'AssertionError: differ\nassert 1 == 2\n  < here'
      r.tests[0].failure.stack_trace.should.equal 'line1\nline2'

    it 'derives start and end time from the suite timestamp and the case time, one case after the other', ->
      r = parseJunit([suite('<testcase classname="c" name="a" time="2"/><testcase classname="c" name="b" time="1"/>')])
      r.tests[0].start_time.getTime().should.equal Date.parse('2024-01-01T10:00:00')
      r.tests[0].end_time.getTime().should.equal Date.parse('2024-01-01T10:00:00') + 2000
      r.tests[1].start_time.getTime().should.equal Date.parse('2024-01-01T10:00:00') + 2000

    it 'falls back to the import time when there is no timestamp', ->
      r = parseJunit([suite('<testcase classname="c" name="a"/>', 'name="s"')], { importTime: 1000 })
      r.tests[0].start_time.getTime().should.equal 1000

    it 'keeps system-err, properties and classname in info, and trims long output', ->
      big = new Array(30000).join('x')
      r = parseJunit([suite("<testcase classname=\"c\" name=\"a\"><properties><property name=\"k\" value=\"v\"/></properties><system-err>err</system-err><system-out>#{big}</system-out></testcase>")])
      info = r.tests[0].info
      info.classname.should.equal 'c'
      info.system_err.should.equal 'err'
      info.properties.should.eql { k: 'v' }
      info.system_out.length.should.be.below 10100

    it 'trims a very long stack trace', ->
      big = new Array(40000).join('y')
      r = parseJunit([suite("<testcase classname=\"c\" name=\"a\"><failure message=\"m\">#{big}</failure></testcase>")])
      r.tests[0].failure.stack_trace.length.should.be.below 20100

  describe 'retries (Surefire)', ->
    it 'flakyFailure: a failed attempt, then a passing rerun', ->
      r = parseJunit([suite('<testcase classname="c" name="t"><flakyFailure message="boom">s1</flakyFailure></testcase>')])
      statuses(r).should.eql ['c.t:FAIL', 'c.t:RERUN_PASS']
      r.tests.map((t) -> t.is_rerun).should.eql [false, true]
      r.tests[0].failure.error_message.should.equal 'boom'

    it 'several flaky attempts: one FAIL, the rest RERUN_FAIL, then RERUN_PASS', ->
      r = parseJunit([suite('<testcase classname="c" name="t"><flakyFailure message="a">x</flakyFailure><flakyError message="b">y</flakyError></testcase>')])
      statuses(r).should.eql ['c.t:FAIL', 'c.t:RERUN_FAIL', 'c.t:RERUN_PASS']

    it 'rerunFailure after a plain failure: the test kept failing', ->
      r = parseJunit([suite('<testcase classname="c" name="t"><failure message="a">x</failure><rerunFailure message="b">y</rerunFailure><rerunError message="c">z</rerunError></testcase>')])
      statuses(r).should.eql ['c.t:FAIL', 'c.t:RERUN_FAIL', 'c.t:RERUN_FAIL']

    it 'orders the attempts so the last one has the latest start_time', ->
      r = parseJunit([suite('<testcase classname="c" name="t" time="1"><flakyFailure message="a">x</flakyFailure></testcase>')])
      r.tests[1].start_time.getTime().should.be.above r.tests[0].start_time.getTime()

  describe 'uid template', ->
    it 'defaults to classname.name, and to the name alone when there is no classname', ->
      statuses(parseJunit([suite('<testcase classname="c.A" name="t"/><testcase name="solo"/>')])).should.eql ['c.A.t:PASS', 'solo:PASS']

    it 'accepts a custom template', ->
      statuses(parseJunit([suite('<testcase classname="c.A" name="t"/>')], { uidTemplate: '{name}' })).should.eql ['t:PASS']

    it 'rejects unknown placeholders and templates with none', ->
      parseJunit([suite('')], { uidTemplate: '{nope}' }).error.should.match /unknown placeholder/
      parseJunit([suite('')], { uidTemplate: 'fixed' }).error.should.match /at least one/
      (validateTemplate('{classname}.{name}') is null).should.equal true

  describe 'other tools (samples written from each tool\'s documented format, not produced by running the tool)', ->
    it 'Go (gotestsum): package as classname, suite-level properties, empty type', ->
      xml = '<testsuites tests="3" failures="1"><testsuite tests="3" failures="1" name="example.com/app/pkg" timestamp="2024-02-01T09:00:00Z"><properties><property name="go.version" value="go1.22"/></properties><testcase classname="example.com/app/pkg" name="TestA" time="0.000"/><testcase classname="example.com/app/pkg" name="TestB/sub_case" time="0.010"><failure message="Failed" type="">    b_test.go:12: got 1 want 2</failure></testcase><testcase classname="example.com/app/pkg" name="TestC" time="0.000"><skipped message="b_test.go:20: not now"/></testcase></testsuite></testsuites>'
      r = parseJunit([xml])
      statuses(r).should.eql ['example.com/app/pkg.TestA:PASS', 'example.com/app/pkg.TestB/sub_case:FAIL', 'example.com/app/pkg.TestC:SKIP']
      r.tests[1].failure.error_message.should.equal 'Failed'

    it '.NET (JunitXml.TestLogger): the class name is already part of name, so it is not doubled', ->
      xml = '<testsuites><testsuite name="App.Tests.dll" tests="2" timestamp="2024-02-01T09:00:00"><testcase classname="App.Tests.CartTests" name="App.Tests.CartTests.Total_IncludesTax" time="0.02"/><testcase classname="App.Tests.CartTests" name="App.Tests.CartTests.Broken" time="0.01"><failure message="Assert.Equal() Failure" type="Xunit.Sdk.EqualException">at App.Tests.CartTests.Broken() in CartTests.cs:line 14</failure><system-out>log line</system-out></testcase></testsuite></testsuites>'
      r = parseJunit([xml])
      statuses(r).should.eql ['App.Tests.CartTests.Total_IncludesTax:PASS', 'App.Tests.CartTests.Broken:FAIL']

    it 'Jest (jest-junit): classname and name are both the full title', ->
      xml = '<testsuites name="jest tests"><testsuite name="Cart" tests="1"><testcase classname="Cart adds tax" name="Cart adds tax" time="0.004"/></testsuite></testsuites>'
      statuses(parseJunit([xml])).should.eql ['Cart adds tax:PASS']

    it 'Gradle: method names with parentheses, system-out at the suite level is ignored', ->
      xml = '<?xml version="1.0" encoding="UTF-8"?><testsuite name="com.acme.InvoiceTest" tests="2" skipped="0" failures="1" errors="0" timestamp="2024-02-01T09:00:00" hostname="ci" time="0.3"><properties/><testcase name="totalIncludesTax()" classname="com.acme.InvoiceTest" time="0.1"/><testcase name="roundsUp()" classname="com.acme.InvoiceTest" time="0.2"><failure message="org.opentest4j.AssertionFailedError: expected: &lt;112&gt; but was: &lt;110&gt;" type="org.opentest4j.AssertionFailedError">org.opentest4j.AssertionFailedError: expected</failure></testcase><system-out><![CDATA[suite log]]></system-out><system-err><![CDATA[]]></system-err></testsuite>'
      r = parseJunit([xml])
      statuses(r).should.eql ['com.acme.InvoiceTest.totalIncludesTax():PASS', 'com.acme.InvoiceTest.roundsUp():FAIL']
      r.tests[1].failure.error_message.should.equal 'org.opentest4j.AssertionFailedError: expected: <112> but was: <110>'

    it 'does not drop the class name when name only starts with the same letters', ->
      statuses(parseJunit(['<testsuite name="s"><testcase classname="Cart" name="CartTotal"/></testsuite>'])).should.eql ['Cart.CartTotal:PASS']

  describe 'duplicates', ->
    it 'keeps both rows and lists the uid when two cases share a uid', ->
      r = parseJunit([suite('<testcase classname="c" name="t"/>'), suite('<testcase classname="c" name="t"><failure message="m">s</failure></testcase>')])
      r.duplicate_uids.should.eql [{ uid: 'c.t', count: 2 }]
      r.tests.length.should.equal 2

    it 'puts the worst result last, whatever the file order, so close does not let a pass hide a failure', ->
      failing = suite('<testcase classname="c" name="t"><failure message="m">s</failure></testcase>')
      passing = suite('<testcase classname="c" name="t"/>', 'name="p" timestamp="2030-01-01T00:00:00"')
      r = parseJunit([failing, passing])
      last = r.tests.slice().sort((a, b) -> a.start_time - b.start_time).pop()
      last.status.should.equal 'FAIL'

    it 'does not count the attempts of one retried test as duplicates', ->
      r = parseJunit([suite('<testcase classname="c" name="t"><flakyFailure message="a">x</flakyFailure></testcase>')])
      r.duplicate_uids.should.eql []

  describe 'bad input', ->
    it 'reports invalid XML with the file number', ->
      r = parseJunit([suite(''), '<a><b></a>'])
      r.error.should.match /^file 2 is not valid JUnit XML: /

    it 'rejects a file that is not JUnit', ->
      parseJunit(['<html></html>']).error.should.match /root element/

    it 'counts a case without a name as invalid and skips it', ->
      r = parseJunit([suite('<testcase classname="c" name=""/><testcase classname="c" name="ok"/>')])
      r.invalid.should.equal 1
      statuses(r).should.eql ['c.ok:PASS']

    it 'rejects a DOCTYPE, so an entity bomb is never expanded', ->
      bomb = '<?xml version="1.0"?><!DOCTYPE lolz [<!ENTITY lol "lol"><!ENTITY lol2 "&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;">]><testsuite name="s"><testcase name="&lol2;"/></testsuite>'
      parseJunit([bomb]).error.should.match /DOCTYPE/

    it 'accepts a testsuites root with no suites', ->
      r = parseJunit(['<testsuites/>'])
      r.tests.should.eql []

    it 'strips a byte order mark', ->
      statuses(parseJunit(['﻿' + suite('<testcase classname="c" name="t"/>')])).should.eql ['c.t:PASS']
