// Reads `config` and `instructions` for the claude-bot action.
'use strict'
const config = require('../lib/config.js')

// One flag for claude_args. claude-code-action drops each line that starts with `#`,
// also inside quotes, so a heading becomes bold and any other such line gets a `\`.
function append(instructions) {
  const text = instructions.trimEnd()
    .replace(/^[ \t]*#+[ \t]+(.*\S)[ \t]*$/gm, '**$1**')
    .replace(/^([ \t]*)#/gm, '$1\\#')
  return text.trim() ? `--append-system-prompt '${text.replaceAll("'", "'\\''")}'` : ''
}

function setup({ CONFIG = '', INSTRUCTIONS = '' }) {
  return { ...config.read(CONFIG, require('./steps.js')), instructions: append(INSTRUCTIONS) }
}

module.exports = async ({ core }) => {
  try {
    const { instructions, ...steps } = setup(process.env)
    for (const [name, options] of Object.entries(steps)) core.setOutput(name, JSON.stringify(options))
    core.setOutput('instructions', instructions)
  } catch (e) {
    core.setFailed(`claude-bot: ${e.message}`)
  }
}
module.exports.setup = setup
