// The `config` input of an action that wraps other actions: YAML text with one
// property per wrapped step, and under it that step's own input names.
//
//   review:
//     show_full_output: true
//
// read() returns, for each step, every input of the wrapped action: the repo's
// value, or else the kit's default, or else the wrapped action's own. The action
// binds each one, so a value reaches the step unchanged and is never part of a command.
'use strict'
const yaml = require('./js-yaml.min.js')
const wrapped = require('./wrapped.json')

// steps: { <property>: { action: 'owner/repo', kit: { <input>: '<why, or what to use>' },
//                       defaults: { <input>: '<the kit's own default>' } } }
// A step that the kit runs itself has `inputs` (name to default) and a `name`, in
// place of `action`.
function read(text, steps) {
  let data
  try {
    data = yaml.load(text, { schema: yaml.FAILSAFE_SCHEMA }) ?? {}
  } catch (e) {
    throw new Error(`config is not valid YAML: ${e.reason || e.message}`)
  }
  if (typeof data !== 'object' || Array.isArray(data)) throw new Error('config must map a step to its options')
  for (const name of Object.keys(data)) {
    if (!Object.hasOwn(steps, name)) throw new Error(`config has no step "${name}". It has: ${Object.keys(steps).join(', ')}`)
  }
  const result = {}
  for (const [name, { action, name: label = action, inputs = wrapped[action]?.inputs, kit = {}, defaults = {} }] of Object.entries(steps)) {
    const given = data[name] ?? {}
    if (typeof given !== 'object' || Array.isArray(given)) throw new Error(`config: ${name} must map options to values`)
    result[name] = Object.fromEntries(Object.entries({ ...inputs, ...defaults }).filter(([k]) => !Object.hasOwn(kit, k)))
    for (const [key, value] of Object.entries(given)) {
      if (!Object.hasOwn(inputs, key)) throw new Error(`config: ${name}: ${label} has no option "${key}"`)
      if (Object.hasOwn(kit, key)) throw new Error(`config: ${name}.${key} cannot be set here: ${kit[key]}`)
      // Every plain value is read as text, so 1.10 and 007 stay as written.
      if (typeof value !== 'string') throw new Error(`config: ${name}.${key} must be one value. Use "|" for text on several lines`)
      result[name][key] = value
    }
  }
  return result
}

module.exports = { read }
