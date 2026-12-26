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
// kit's own, and is left out. So is each one that the action's steps.js refuses, which
// then keeps its real default. The options come from the action.yml of the version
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

// GET with up to three more tries, because one HTTP 503 of GitHub must not fail CI.
async function get(url, fetchIt = fetch, wait = 2000, headers = {}) {
  for (let tries = 1; ; tries++) {
    const res = await fetchIt(url, { headers, signal: AbortSignal.timeout(20000) }).catch(error => ({ status: 0, error }))
    if (tries === 4 || (res.status !== 0 && res.status !== 429 && res.status < 500)) {
      if (res.error) throw res.error
      return res
    }
    await new Promise(resolve => setTimeout(resolve, wait * tries))
  }
}

// The inputs in the action.yml of that commit. raw.githubusercontent.com can answer
// HTTP 503 for minutes, so GitHub's API is asked too before this fails.
async function inputsOf(action, sha, getIt = get) {
  const token = process.env.GH_TOKEN
  for (const name of ['action.yml', 'action.yaml']) {
    const url = `https://raw.githubusercontent.com/${action}/${sha}/${name}`
    let res = await getIt(url).catch((error) => ({ status: error.message }))
    if (!res.ok && res.status !== 404) {
      console.log(`${url} answered ${res.status}. Asking the API.`)
      res = await getIt(`https://api.github.com/repos/${action}/contents/${name}?ref=${sha}`, undefined, undefined, {
        accept: 'application/vnd.github.raw+json', ...(token && { authorization: `Bearer ${token}` }),
      })
    }
    if (res.ok) return yaml.load(await res.text()).inputs ?? {}
    if (res.status !== 404) throw new Error(`${name} of ${action}@${sha}: HTTP ${res.status}`)
  }
  throw new Error(`${action}@${sha} has no action.yml`)
}

// The text of an action.yml with its bound lines written anew. Adds to `wrapped`
// what it learns about each action. inputs(action, sha) gives that action's inputs.
async function bind(text, steps, wrapped, inputs) {
  const lines = text.split('\n')
  const out = []
  for (let i = 0; i < lines.length; i++) {
    out.push(lines[i])
    const start = lines[i].match(/^( +)# bind ([a-z_-]+)$/)
    if (!start) continue
    const [, indent, property] = start
    const end = lines.indexOf(`${indent}# end bind`, i)
    if (end < 0) throw new Error(`line ${i + 1}: no "# end bind"`)
    if (!steps[property]) throw new Error(`line ${i + 1}: steps.js has no "${property}"`)
    const uses = lines.slice(0, i).findLast((l) => /^\s+(- )?uses:/.test(l))?.match(/uses: ([\w.-]+\/[\w.-]+)@([0-9a-f]{40})/)
    if (!uses) throw new Error(`line ${i + 1}: the step must pin a commit SHA`)
    const [, action, sha] = uses
    if (wrapped[action] && wrapped[action].sha !== sha) throw new Error(`${action} is pinned to two versions`)
    wrapped[action] ??= { sha, ...defaults(action, await inputs(action, sha)) }
    const skip = new Set(Object.keys(steps[property].kit ?? {}))
    for (let j = end + 1; j < lines.length && (lines[j] === '' || lines[j].startsWith(indent)); j++) {
      const key = lines[j].match(new RegExp(`^${indent}([\\w-]+):`))
      if (key) skip.add(key[1])
    }
    for (const name of Object.keys(wrapped[action].inputs)) {
      if (skip.has(name)) continue
      const fallback = wrapped[action].expressions[name]
      out.push(`${indent}${name}: \${{ fromJSON(steps.config.outputs.${property})['${name}']${fallback ? ` || ${fallback}` : ''} }}`)
    }
    out.push(lines[end])
    i = end
  }
  return out.join('\n')
}

// Each input's default. One that is an expression cannot be passed as text, so it
// goes into the bound line.
function defaults(action, inputs) {
  const result = { inputs: {}, expressions: {} }
  for (const name of Object.keys(inputs).sort()) {
    const value = String(inputs[name]?.default ?? '')
    const expression = value.match(/^\$\{\{(.*)\}\}$/)
    if (value.includes('${{') && !expression) throw new Error(`${action}: the default of ${name} mixes text and an expression`)
    result.inputs[name] = expression ? '' : value
    if (expression) result.expressions[name] = expression[1].trim()
  }
  return result
}

async function main() {
  const wrapped = {}
  for (const dir of fs.readdirSync(root)) {
    const file = path.join(root, dir, 'action.yml')
    const steps = path.join(root, dir, 'steps.js')
    if (!fs.existsSync(file) || !fs.existsSync(steps)) continue
    try {
      write(file, await bind(fs.readFileSync(file, 'utf8'), require(steps), wrapped, inputsOf))
    } catch (e) {
      throw new Error(`${dir}/action.yml: ${e.message}`)
    }
  }
  const sorted = Object.fromEntries(Object.keys(wrapped).sort().map((a) => [a, wrapped[a]]))
  write(path.join(root, 'lib', 'wrapped.json'), JSON.stringify(sorted, null, 2) + '\n')
  if (check && changed.length) {
    console.log(`::error::Not up to date: ${changed.join(', ')}. Run: node tools/bind.js`)
    process.exit(1)
  }
  console.log(changed.length ? `Wrote ${changed.join(', ')}` : 'Up to date')
}
if (require.main === module) main().catch((e) => { console.log(`::error::${e.message}`); process.exit(1) })
module.exports = { bind, get, inputsOf }
