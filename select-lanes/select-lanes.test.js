// Both directions matter: a lane's change must select it, and an unrelated one
// must not. A mistake in the file must fail, never select nothing.
'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const run = require('./select-lanes.js')
const { select } = run
const F = '.github/ci-paths.yml'
const data = (name) => fs.readFileSync(path.join(__dirname, 'testdata', name), 'utf8')
const flat = ({ lanes, docs_only }) => [...Object.values(lanes), docs_only].join(' ')

test("ScadBuddy's own table selects the same lanes", () => {
  const filters = data('scadbuddy.yml')
  const cases = data('scadbuddy.cases').split('\n').filter((l) => l && !l.startsWith('#'))
  assert.equal(cases.length, 86)
  for (const line of cases) {
    const [want, paths] = line.split(' | ')
    assert.equal(flat(select(filters, F, paths.split(' '))), want, paths)
  }
  assert.equal(flat(select(filters, F, [])), 'false false false false false false false false')
  assert.equal(flat(select(filters, F, null)), 'true true true true true true true false')
})

test('lanes and docs', () => {
  const web = (more, ...changed) => { const r = select(`web: ['web/**']\n${more}`, F, changed); return [r.lanes.web, r.docs_only] }
  assert.deepEqual(web('', 'README.md'), [false, false], 'with no docs filter, Markdown is code')
  assert.deepEqual(web('', 'web/a.ts'), [true, false])
  assert.deepEqual(web("docs: ['**.md']", 'web/README.md'), [false, true])
  assert.deepEqual(web("docs: ['**.md']", 'web/README.md', 'x.go'), [false, false])
  assert.deepEqual(web("docs: ['**.md', '!web/spec.md']", 'web/spec.md'), [true, false])
  assert.deepEqual(web("docs: ['**']", F), [true, false], 'a change to the filters file selects every lane')
  assert.equal(select('web: [web/**]', './x.yml', ['x.yml']).lanes.web, true)
  assert.deepEqual(Object.keys(select("_part: [a]\nweb: [b]\ndocs: [c]", F, null).lanes), ['web'])
})

test('a mistake fails', () => {
  for (const text of ['', 'web: web/**', 'web: []', 'docs: [a]', "web: [a]\ndocs: ['!b']", '_x: [a]', 'web: [a]\nweb: [b]', 'web: [*nope]', "web: ['re:(']", '1x: [a]']) {
    assert.throws(() => select(text, F, ['a']), undefined, JSON.stringify(text))
  }
})

test('a file outside the repo fails', () => assert.throws(() => select('web: [a]', '/x.yml', null), /in the repo/))

test('the step', async () => {
  const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'lanes-'))
  const file = (name, text) => { const p = path.join(dir, name); fs.writeFileSync(p, text); return p }
  file('f.yml', 'web: [web/**]\napi: [api/**]')
  const FILE = path.relative(process.cwd(), path.join(dir, 'f.yml'))
  const step = async (env) => {
    const out = {}
    Object.assign(process.env, { FILE, CHANGED: file('c', 'web/a\n'), READ: 'true', ALL: 'false' }, env)
    await run({ core: { setOutput: (k, v) => { out[k] = v }, setFailed: (m) => { out.failed = m }, info() {} } })
    return out
  }
  assert.deepEqual(await step({}), { lanes: '{"web":true,"api":false}', docs_only: 'false', diff_read: 'true' })
  for (const env of [{ READ: 'false' }, { ALL: 'true' }]) {
    assert.deepEqual(await step(env), { lanes: '{"web":true,"api":true}', docs_only: 'false', diff_read: 'false' })
  }
  assert.deepEqual(Object.keys(await step({ FILE: 'none.yml' })), ['failed'])
})
