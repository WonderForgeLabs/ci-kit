'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const { bind } = require('./bind.js')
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
