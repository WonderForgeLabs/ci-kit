#!/usr/bin/env node
// Binds every option of a wrapped action to the `config` input of ours.
//
//   node tools/bind.js            rewrites lib/wrapped.json and the bound lines
//   node tools/bind.js --check    fails when that would change something
//
// GitHub has no way to pass a whole `with:` from an expression, so each option
// needs its own line. In an action.yml, this writes the lines between
//   # bind <config property>
//   # end bind
// at the top of a `with:`. An option that the same `with:` sets below them is the
// kit's own, and is left out. The options come from the action.yml of the version
// that the step pins, so an update by Dependabot that adds or removes an option
// fails the check until this has run again.
'use strict'
const fs = require('node:fs')
const path = require('node:path')
const yaml = require('../lib/js-yaml.min.js')
const root = path.join(__dirname, '..')
const check = process.argv.includes('--check')
const changed = []

function write(file, text) {
  if (fs.existsSync(file) && fs.readFileSync(file, 'utf8') === text) return
  changed.push(path.relative(root, file))
  if (!check) fs.writeFileSync(file, text)
}

async function inputsOf(action, sha) {
  for (const name of ['action.yml', 'action.yaml']) {
    const url = `https://raw.githubusercontent.com/${action}/${sha}/${name}`
    const res = await fetch(url, { signal: AbortSignal.timeout(20000) })
    if (res.ok) return yaml.load(await res.text()).inputs ?? {}
    if (res.status !== 404) throw new Error(`${url} answered HTTP ${res.status}`)
  }
  throw new Error(`${action}@${sha} has no action.yml`)
}

async function main() {
  const files = fs.readdirSync(root).map((d) => path.join(root, d, 'action.yml')).filter((f) => fs.existsSync(f))
  const wrapped = {}
  for (const file of files) {
    const lines = fs.readFileSync(file, 'utf8').split('\n')
    const out = []
    for (let i = 0; i < lines.length; i++) {
      const start = lines[i].match(/^( +)# bind ([a-z_-]+)$/)
      if (!start) { out.push(lines[i]); continue }
      const [, indent, property] = start
      const end = lines.indexOf(`${indent}# end bind`, i)
      if (end < 0) throw new Error(`${file}:${i + 1}: no "# end bind"`)
      const uses = lines.slice(0, i).findLast((l) => /^\s+(- )?uses:/.test(l)).match(/uses: ([\w.-]+\/[\w.-]+)@([0-9a-f]{40})/)
      if (!uses) throw new Error(`${file}:${i + 1}: the step must pin a commit SHA`)
      const [, action, sha] = uses
      if (wrapped[action] && wrapped[action].sha !== sha) throw new Error(`${action} is pinned to two versions`)
      if (!wrapped[action]) {
        const inputs = await inputsOf(action, sha)
        wrapped[action] = { sha, inputs: {}, expressions: {} }
        for (const name of Object.keys(inputs).sort()) {
          const value = String(inputs[name]?.default ?? '')
          const expression = value.match(/^\$\{\{(.*)\}\}$/)
          if (value.includes('${{') && !expression) throw new Error(`${action}: the default of ${name} mixes text and an expression`)
          wrapped[action].inputs[name] = expression ? '' : value
          if (expression) wrapped[action].expressions[name] = expression[1].trim()
        }
      }
      const own = new Set()
      for (let j = end + 1; j < lines.length && (lines[j] === '' || lines[j].startsWith(indent)); j++) {
        const key = lines[j].match(new RegExp(`^${indent}([\\w-]+):`))
        if (key) own.add(key[1])
      }
      out.push(lines[i])
      for (const name of Object.keys(wrapped[action].inputs)) {
        if (own.has(name)) continue
        const fallback = wrapped[action].expressions[name]
        out.push(`${indent}${name}: \${{ fromJSON(steps.config.outputs.${property})['${name}']${fallback ? ` || ${fallback}` : ''} }}`)
      }
      out.push(lines[end])
      i = end
    }
    write(file, out.join('\n'))
  }
  const sorted = Object.fromEntries(Object.keys(wrapped).sort().map((a) => [a, wrapped[a]]))
  write(path.join(root, 'lib', 'wrapped.json'), JSON.stringify(sorted, null, 2) + '\n')
  if (check && changed.length) {
    console.log(`::error::Not up to date: ${changed.join(', ')}. Run: node tools/bind.js`)
    process.exit(1)
  }
  console.log(changed.length ? `Wrote ${changed.join(', ')}` : 'Up to date')
}
main().catch((e) => { console.log(`::error::${e.message}`); process.exit(1) })
