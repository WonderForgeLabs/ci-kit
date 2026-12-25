'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const { execFileSync } = require('node:child_process')
const { setup } = require('./setup.js')

const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'setup-'))
const git = (...a) => execFileSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@example.invalid', ...a], { cwd: dir, encoding: 'utf8' })
const write = (files) => {
  for (const [f, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, f)), { recursive: true })
    fs.writeFileSync(path.join(dir, f), text)
  }
  git('add', '-A'); git('commit', '-qm', 'x')
}
const at = (PATHS, CONFIG = '') => setup({ PATHS, CONFIG, BASE: 'main' }, dir)

git('init', '-q', '-b', 'main')
write({ '.github/ci-paths.yml': 'web: [web/**]\napi: [api/**]\n', 'web/old': '1' })
git('update-ref', 'refs/remotes/origin/main', 'HEAD')
// The pull request widens a filter for itself. That must not count.
write({ '.github/ci-paths.yml': "web: ['!**']\nmine: [web/**]\n", 'web/a b.ts': '1', 'other/é.txt': '1' })

test('no paths: everything is reviewed', () => {
  const r = at('')
  assert.equal(r.nothing, false)
  assert.equal(r.paths, 'Review every changed file.')
  assert.equal(at('**').paths, 'Review every changed file.')
})
test('a filter by name comes from the base branch', () => {
  const r = at('web')
  assert.equal(r.nothing, false)
  assert.match(r.paths, /^Only these 2 of the 3 changed files are in scope:\n\n- "\.github\/ci-paths\.yml"\n- "web\/a b\.ts"\n/)
  assert.throws(() => at('mine'), /no filter "mine"/)
})
test('an edit of the filters alone is reviewed', () => {
  const r = at('api')
  assert.equal(r.nothing, false)
  assert.match(r.paths, /Only these 1 of the 3 changed files are in scope:\n\n- "\.github\/ci-paths\.yml"/)
})
test('patterns in the input', () => assert.match(at('other/**').paths, /- "other\/é\.txt"/))
test('nothing in scope', () => {
  git('update-ref', 'refs/remotes/origin/main', 'HEAD')
  write({ 'other/b': '1' })
  assert.equal(at('mine').nothing, true)
  assert.equal(at('docs/**\nREADME.md').nothing, true)
  assert.equal(at('other/**').nothing, false)
})
test('what can set paths is always reviewed', () => {
  for (const f of ['.github/workflows/called.yml', '.github/actions/review/run.sh', 'ci/review/action.yml', 'action.yaml']) {
    git('update-ref', 'refs/remotes/origin/main', 'HEAD')
    write({ [f]: 'paths: none/**' })
    assert.equal(at('none/**').nothing, false, f)
  }
})
test('many files are not listed one by one', () => {
  git('update-ref', 'refs/remotes/origin/main', 'HEAD')
  write(Object.fromEntries(Array.from({ length: 201 }, (_, i) => [`many/${i}`, 'x'])))
  write({ 'one': 'x' })
  assert.match(at('many/**').paths, /^201 of the 202 changed files are in scope: everything under \.github.*\n\nmany\/\*\*\n/)
})
test('config reaches each step alone', () => {
  const r = at('', 'review:\n  show_full_output: true\n')
  assert.equal(r.review.show_full_output, 'true')
  assert.equal(r.classify.show_full_output, 'false')
  assert.equal(r.review.allowed_bots, '*', 'a pull request from Dependabot is reviewed')
  assert.equal(at('', 'review: {allowed_bots: renovate}').review.allowed_bots, 'renovate')
  assert.throws(() => at('', 'review:\n  settings: x\n'), /cannot be set here/)
})
