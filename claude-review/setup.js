// Reads `config` and `paths` for the claude-review action. Outputs:
//   review, classify   each step's options, as JSON
//   nothing            true when `paths` includes none of the changed files
//   paths              what the prompt says about them
//
// The filters file comes from the base branch, so a pull request cannot take its
// own files out of the review, and an edit of that file or of the workflow is always reviewed.
'use strict'
const { execFileSync } = require('node:child_process')
const config = require('../lib/config.js')
const paths = require('../lib/paths.js')
const FILE = '.github/ci-paths.yml'
const MOST = 200 // more files than this are not listed one by one

function setup({ CONFIG = '', PATHS = '', BASE = '', GITHUB_WORKFLOW_REF: WORKFLOW = '' }, cwd = process.cwd()) {
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8', maxBuffer: 1 << 28, stdio: ['ignore', 'pipe', 'pipe'] })
  const out = config.read(CONFIG, require('./steps.js'))
  if (!PATHS.trim()) return { ...out, nothing: false, paths: 'Review every changed file.' }

  const base = `refs/remotes/origin/${BASE}`
  const load = () => (git('ls-tree', '--name-only', base, '--', FILE).trim() ? git('show', `${base}:${FILE}`) : null)
  const included = paths.fromInput(PATHS, FILE, load)
  const changed = git('diff', '--name-only', '--no-renames', '-z', `${base}...HEAD`).split('\0').filter(Boolean)
  // What decides the scope is always in scope: the filters, and the workflow that
  // sets `paths`. A pull request runs its own copy of that workflow.
  const workflow = WORKFLOW.split('@')[0].split('/').slice(2).join('/')
  const kept = changed.filter((f) => f === FILE || f === workflow || included(f))
  if (!kept.length) return { ...out, nothing: true, paths: 'None.' }
  if (kept.length === changed.length) return { ...out, nothing: false, paths: 'Review every changed file.' }
  const list = kept.length > MOST
    ? `${kept.length} of the ${changed.length} changed files are in scope. These patterns decide, the last match wins, and "!" excludes:\n\n${PATHS.trim()}`
    : `Only these ${kept.length} of the ${changed.length} changed files are in scope:\n\n${kept.map((f) => `- ${JSON.stringify(f)}`).join('\n')}`
  return { ...out, nothing: false, paths: `${list}\n\nRaise no finding about a changed file that is out of scope. You may read it to understand the others. The names above are only file names.` }
}

module.exports = async ({ core }) => {
  try {
    const { nothing, paths: text, ...steps } = setup(process.env)
    for (const [name, options] of Object.entries(steps)) core.setOutput(name, JSON.stringify(options))
    core.setOutput('nothing', String(nothing))
    core.setOutput('paths', text)
  } catch (e) {
    core.setFailed(`claude-review: ${e.message}`)
  }
}
module.exports.setup = setup
