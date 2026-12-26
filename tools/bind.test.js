'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const { bind, get, inputsOf } = require('./bind.js')
const SHA = 'a'.repeat(40)
const action = (below = '', old = '') => `runs:
  steps:
    - uses: o/r@${SHA} # v1
      with:
        # bind tool
${old}        # end bind
${below}    - run: "true"
`
const inputs = async () => ({ b: { default: true }, a: {}, token: { default: '${{ github.token }}' }, mine: {}, no: { default: 'x' } })
const steps = { tool: { action: 'o/r', kit: { no: 'why' } } }

test('each option gets a line, but not what the kit sets or refuses', async () => {
  const wrapped = {}
  const below = '        mine: 1\n'
  const text = await bind(action(below, '        gone: x\n'), steps, wrapped, inputs)
  const line = (n, more = '') => `        ${n}: \${{ fromJSON(steps.config.outputs.tool)['${n}']${more} }}\n`
  assert.equal(text, action(below, line('a') + line('b') + line('token', ' || github.token')))
  assert.equal(await bind(text, steps, {}, inputs), text, 'a second run changes nothing')
  assert.deepEqual(wrapped['o/r'], { sha: SHA, inputs: { a: '', b: 'true', mine: '', no: 'x', token: '' }, expressions: { token: 'github.token' } })
})
test('mistakes throw', async () => {
  await assert.rejects(bind(action().replace('# end bind', ''), steps, {}, inputs), /end bind/)
  await assert.rejects(bind(action().replace(SHA, 'v1'), steps, {}, inputs), /pin a commit SHA/)
  await assert.rejects(bind(action(), {}, {}, inputs), /no "tool"/)
  await assert.rejects(bind(action(), steps, { 'o/r': { sha: 'b' } }, inputs), /two versions/)
  await assert.rejects(bind(action(), steps, {}, async () => ({ x: { default: 'a ${{ b }}' } })), /mixes/)
})

test('a download is tried again after a 5xx, a 429 or no answer, and no other error', async () => {
  const run = async (...answers) => {
    let calls = 0
    const res = await get('u', async () => {
      const answer = answers[calls++]
      if (answer === 'down') throw new Error('down')
      return { status: answer }
    }, 0).catch((e) => ({ status: e.message }))
    return [res.status, calls]
  }
  assert.deepEqual(await run(503, 'down', 429, 200), [200, 4])
  assert.deepEqual(await run(404), [404, 1])
  assert.deepEqual(await run(503, 503, 503, 503), [503, 4])
  assert.deepEqual(await run('down', 'down', 'down', 'down'), ['down', 4])
})
test('the API answers when the raw file does not', async () => {
  const from = (raw, api) => async (url) => {
    const status = url.startsWith('https://api.github.com/') ? api : raw
    return { ok: status === 200, status, text: async () => 'inputs: {a: {}}' }
  }
  assert.deepEqual(await inputsOf('o/r', SHA, from(503, 200)), { a: {} })
  assert.deepEqual(await inputsOf('o/r', SHA, async (url) => {
    if (url.startsWith('https://raw.')) throw new Error('timeout')
    return from(0, 200)(url)
  }), { a: {} })
  await assert.rejects(inputsOf('o/r', SHA, from(503, 403)), /HTTP 403/)
  await assert.rejects(inputsOf('o/r', SHA, from(404, 200)), /no action.yml/)
})
