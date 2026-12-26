'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const { update } = require('./update-linters.js')
const line = (sha, v) => `lint x86_64 ${sha.repeat(64)} https://github.com/o/lint/releases/download/v${v}/lint_${v}_linux.tar.gz\n`
// GitHub, whose newest release of o/lint is `v`.
const github = (v, status = 200) => async (url) => url.endsWith('/latest')
  ? { ok: true, url: `https://github.com/o/lint/releases/tag/${v}` }
  : { ok: status === 200, status, arrayBuffer: async () => Buffer.from(url) }

test('a newer release brings its URL and its SHA-256', async () => {
  const { text, changes } = await update(`# note\n${line('a', '1.9.0')}`, github('v1.10.0'))
  assert.deepEqual(changes, ['lint 1.9.0 to 1.10.0'])
  const url = 'https://github.com/o/lint/releases/download/v1.10.0/lint_1.10.0_linux.tar.gz'
  const sha = require('node:crypto').createHash('sha256').update(url).digest('hex')
  assert.equal(text, `# note\nlint x86_64 ${sha} ${url}\n`)
})
test('the same release, or an older one, changes nothing', async () => {
  for (const v of ['v1.10.0', 'v1.9.9']) {
    assert.deepEqual(await update(line('a', '1.10.0'), github(v)), { text: line('a', '1.10.0'), changes: [] })
  }
})
test('what cannot be read throws', async () => {
  await assert.rejects(update('lint x86_64 abc https://example.com\n', github('v1.0.0')), /could not be read/)
  await assert.rejects(update(line('a', '1.0.0'), github('nightly')), /no version/)
  await assert.rejects(update(line('a', '1.0.0'), github('v1.1.0', 404)), /HTTP 404/)
})
test('the real tools.txt can be read', async () => {
  const text = require('node:fs').readFileSync(`${__dirname}/../lint/tools.txt`, 'utf8')
  assert.deepEqual((await update(text, github('v0.0.0'))).changes, [])
})
