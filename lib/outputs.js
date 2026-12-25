// The script of an action's config step: reads `config` for its steps.js and gives
// each step's options as one JSON output.
'use strict'
const path = require('node:path')
const config = require('./config.js')

module.exports = ({ core, dir, defaults = {} }) => {
  try {
    const steps = Object.entries(require(path.join(dir, 'steps.js'))).map(([n, s]) => [n, { ...s, defaults: { ...s.defaults, ...defaults[n] } }])
    const options = config.read(process.env.CONFIG ?? '', Object.fromEntries(steps))
    for (const [name, values] of Object.entries(options)) core.setOutput(name, JSON.stringify(values))
  } catch (e) {
    core.setFailed(e.message)
  }
}
