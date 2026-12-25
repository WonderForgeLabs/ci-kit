'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const { setup } = require('./setup.js')
const args = (INSTRUCTIONS) => setup({ INSTRUCTIONS }).instructions

test('instructions become one quoted flag', () => {
  assert.equal(args(''), '')
  assert.equal(args(' \n'), '')
  assert.equal(args('Run `go vet`.\n\nReport "real" output.\n'), "--append-system-prompt 'Run `go vet`.\n\nReport \"real\" output.'")
  assert.equal(args("don't --model x"), "--append-system-prompt 'don'\\''t --model x'")
})
test('no line of them starts with #, because the action drops those', () => {
  assert.equal(args('## About\ntext\n  # Two words \n#12 is open\n  #!/bin/sh'),
    "--append-system-prompt '**About**\ntext\n**Two words**\n\\#12 is open\n  \\#!/bin/sh'")
})
test('config', () => {
  const at = (CONFIG) => setup({ CONFIG })
  assert.equal(at('').claude.additional_permissions, 'actions: read')
  assert.equal(at('claude: {trigger_phrase: "@bot"}').claude.trigger_phrase, '@bot')
  assert.equal(at('app: {owner: me}').app.owner, 'me')
  assert.throws(() => at('claude: {prompt: x}'), /Use the input instructions/)
  assert.throws(() => at('app: {private-key: x}'), /use the inputs app-id/)
})
