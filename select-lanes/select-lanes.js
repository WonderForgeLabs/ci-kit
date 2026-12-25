// Which filters of the path filters file a change matches.
//
// A filter whose name starts with "_" is a part for others to include, and no lane.
// `docs` is special: a path that it includes selects no other lane, and docs_only is
// true when it includes every changed path.
'use strict'
const fs = require('node:fs')
const path = require('node:path')
const { readFilters } = require('../lib/paths.js')

// changed: the changed paths, or null to select every lane.
function select(text, file, changed) {
  if (path.isAbsolute(file)) throw new Error(`file must be a path in the repo, not ${file}`)
  const filters = readFilters(text, file)
  const docs = filters.get('docs')
  if (docs?.onlyExcludes) throw new Error(`${file}: docs has only "!" patterns, so it would count every other path as docs`)
  const names = [...filters.keys()].filter((n) => n !== 'docs' && !n.startsWith('_'))
  if (!names.length) throw new Error(`${file} names no lane`)
  // The filters decide what runs, so a change to them runs everything.
  const all = changed === null || changed.includes(path.posix.normalize(file))
  const code = all ? [] : changed.filter((p) => !docs?.(p))
  return {
    lanes: Object.fromEntries(names.map((n) => [n, all || code.some(filters.get(n))])),
    docs_only: !all && changed.length > 0 && code.length === 0
  }
}

module.exports = async ({ core }) => {
  try {
    const { FILE, CHANGED, READ, ALL } = process.env
    const read = READ === 'true' && ALL !== 'true'
    const changed = read ? fs.readFileSync(CHANGED, 'utf8').split('\n').filter(Boolean) : null
    const { lanes, docs_only } = select(fs.readFileSync(FILE, 'utf8'), FILE, changed)
    core.setOutput('lanes', JSON.stringify(lanes))
    core.setOutput('docs_only', String(docs_only))
    core.setOutput('diff_read', String(read))
    core.info(`Diff read: ${read}. Docs only: ${docs_only}`)
    for (const [name, on] of Object.entries(lanes)) core.info(`  ${on ? 'run ' : 'skip'}  ${name}`)
  } catch (e) {
    core.setFailed(`select-lanes: ${e.message}`)
  }
}
module.exports.select = select
