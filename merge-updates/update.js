// Decides whether a pull request is an update of the kit and nothing else.
'use strict'

const KIT = 'WonderForgeLabs/ci-kit'
const FILE = /^\.github\/(workflows\/[^/]+|actions\/.+\/action)\.ya?ml$/
const PIN = /^(\s*(?:-\s+)?uses:\s*)WonderForgeLabs\/ci-kit\/([a-z0-9-]+)@([0-9a-f]{40})(\s+#\s*)v(\d+)\.(\d+)\.(\d+)\s*$/

function pin(line, file) {
  const m = PIN.exec(line)
  if (!m) throw new Error(`${file} changes a line that is not a pin of ${KIT}`)
  return { same: `${m[1]}${m[2]}${m[4]}`, sha: m[3], version: [m[5], m[6], m[7]].map(Number) }
}

function newer(a, b) {
  const i = [0, 1, 2].find((n) => a[n] !== b[n])
  return i !== undefined && a[i] > b[i]
}

// `files` as the pull request's files API gives them. Returns the version and the
// SHA that every pin moves to, or throws with the reason why it is no plain update.
function read(files, count) {
  if (!files.length || files.length !== count) throw new Error('its files could not all be read')
  const targets = new Map()
  let major = false
  for (const { filename, status, patch } of files) {
    if (status !== 'modified' || !FILE.test(filename)) throw new Error(`it changes ${filename}`)
    if (!patch) throw new Error(`the change of ${filename} could not be read`)
    const lines = patch.split('\n')
    const side = (mark) => lines.filter((l) => l.startsWith(mark)).map((l) => pin(l.slice(1), filename))
    const [before, after] = [side('-'), side('+')]
    if (!after.length || before.length !== after.length) throw new Error(`${filename} adds or removes lines`)
    after.forEach((to, i) => {
      const from = before[i]
      if (from.same !== to.same) throw new Error(`${filename} changes more than the version of a pin`)
      if (!newer(to.version, from.version)) throw new Error(`${filename} does not move to a newer version`)
      if (to.version[0] !== from.version[0]) major = true
      targets.set(`${to.version.join('.')} ${to.sha}`, to)
    })
  }
  if (targets.size !== 1) throw new Error('its pins move to different versions')
  const [{ version, sha }] = targets.values()
  return { version: version.join('.'), sha, major }
}

module.exports = { KIT, read }
