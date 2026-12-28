'use strict'
const { test } = require('node:test')
const assert = require('node:assert')
const fs = require('node:fs')
const path = require('node:path')

const root = path.join(__dirname, '..')

// Each step of an action file, as its lines. No YAML parser: the tests need no install.
function steps(text) {
  const out = []
  for (const line of text.split('\n')) {
    if (/^ {4}- /.test(line)) out.push([])
    if (out.length) out[out.length - 1].push(line)
  }
  return out
}

test('every step that runs Claude keeps its agents in the foreground', () => {
  const files = fs
    .readdirSync(root, { withFileTypes: true })
    .filter((d) => d.isDirectory())
    .map((d) => path.join(d.name, 'action.yml'))
    .filter((f) => fs.existsSync(path.join(root, f)))
  let found = 0
  for (const file of files) {
    const text = fs.readFileSync(path.join(root, file), 'utf8')
    const uses = text.match(/^\s*(- )?uses: anthropics\/claude-code-action@/gm) || []
    const running = steps(text).filter((s) => s.some((l) => /^ +(- )?uses: anthropics\/claude-code-action@/.test(l)))
    assert.equal(running.length, uses.length, `${file}: a step that runs Claude was not read`)
    for (const step of running) {
      found += 1
      const env = step.indexOf('      env:')
      const next = step.findIndex((l, i) => i > env && /^ {0,6}\S/.test(l))
      const block = env < 0 ? [] : step.slice(env + 1, next < 0 ? undefined : next)
      assert.ok(
        block.includes("        CLAUDE_CODE_DISABLE_BACKGROUND_TASKS: '1'"),
        `${file}: "${step[0].trim()}" must set CLAUDE_CODE_DISABLE_BACKGROUND_TASKS`
      )
    }
  }
  assert.ok(found > 0, 'no step that runs Claude was found')
})
