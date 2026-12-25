'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const path = require('node:path')
const outputs = require('./outputs.js')

const run = (CONFIG, more = {}) => {
  const out = {}
  const before = process.env.CONFIG
  process.env.CONFIG = CONFIG
  outputs({ core: { setOutput: (k, v) => { out[k] = v }, setFailed: (m) => { out.failed = m } }, dir: path.join(__dirname, '..', 'npm-publish'), ...more })
  if (before === undefined) delete process.env.CONFIG
  else process.env.CONFIG = before
  return out
}
test('one JSON output for each step', () => {
  const out = run('publish: {args: --dry-run}')
  assert.deepEqual(Object.keys(out), ['node', 'install', 'publish'])
  assert.equal(JSON.parse(out.publish).args, '--dry-run')
  assert.equal(JSON.parse(out.install).args, '')
})
test('defaults come before the repo\'s own values', () => {
  const defaults = { node: { 'node-version': '24', scope: '@o' } }
  const node = JSON.parse(run('node: {node-version: 22}', { defaults }).node)
  assert.deepEqual([node['node-version'], node.scope], ['22', '@o'])
})
test('a mistake fails the step', () => assert.match(run('nope: {}').failed, /no step "nope"/))
