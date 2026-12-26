#!/usr/bin/env node
// Moves each linter in lint/tools.txt to its newest release, with the SHA-256 of what
// GitHub serves now, and VERSION to the kit's next version. Dependabot cannot read
// tools.txt. Prints one line for each update, and nothing when all of them are current.
'use strict'
const crypto = require('node:crypto')
const fs = require('node:fs')
const path = require('node:path')
const { get } = require('./bind.js')

// Whether version `a` is newer than `b`: 1.10 is newer than 1.9, and 1.10.0 is not newer than 1.10.
function newer(a, b) {
  const [x, y] = [a, b].map((v) => v.split('.').map(Number))
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if ((x[i] ?? 0) !== (y[i] ?? 0)) return (x[i] ?? 0) > (y[i] ?? 0)
  }
  return false
}

// The address with the new version, wherever the old one stands on its own: 1.7.1 is not
// a part of 1.7.12.
function moved(url, from, to) {
  const one = new RegExp(`(?<![0-9.])${from.replaceAll('.', '\\.')}(?![0-9]|\\.[0-9])`, 'g')
  return url.replace(/\/download\/.*/, (file) => file.replace(one, to))
}

// The kit's version after `text`, by the rule for linters under "Versions" in README.md.
function nextVersion(text, major) {
  const now = text.match(/^(\d+)\.(\d+)\.\d+\s*$/)
  if (!now) throw new Error(`VERSION is not X.Y.Z: ${text.trim()}`)
  return major ? `${Number(now[1]) + 1}.0.0\n` : `${now[1]}.${Number(now[2]) + 1}.0\n`
}

// The new text of tools.txt, and what changed. fetchIt(url) answers as fetch does.
async function update(text, fetchIt = get) {
  const latest = {}
  const changes = new Set()
  let major = false
  const lines = []
  for (const line of text.split('\n')) {
    const [, tool, machine, repo, version] =
      line.match(/^(\S+) (\S+) [0-9a-f]{64} (https:\/\/github\.com\/[^/]+\/[^/]+)\/releases\/download\/v([0-9.]+)\/\S+$/) ?? []
    if (!tool) {
      if (line && !line.startsWith('#')) throw new Error(`This line of tools.txt could not be read: ${line}`)
      lines.push(line)
      continue
    }
    if (!latest[repo]) {
      // Leads to /releases/tag/vX.Y.Z of the newest release that is no prerelease.
      const { url } = await ok(`${repo}/releases/latest`, fetchIt)
      latest[repo] = url.match(/\/releases\/tag\/v([0-9]+(?:\.[0-9]+)+)$/)?.[1]
      if (!latest[repo]) throw new Error(`${repo} has no version in the address of its newest release: ${url}`)
    }
    if (!newer(latest[repo], version)) {
      lines.push(line)
      continue
    }
    const url = moved(line.split(' ')[3], version, latest[repo])
    const body = Buffer.from(await (await ok(url, fetchIt)).arrayBuffer())
    lines.push(`${tool} ${machine} ${crypto.createHash('sha256').update(body).digest('hex')} ${url}`)
    major ||= version.split('.')[0] !== latest[repo].split('.')[0]
    changes.add(`${tool} ${version} to ${latest[repo]}`)
  }
  return { text: lines.join('\n'), changes: [...changes], major }
}

async function ok(url, fetchIt) {
  const res = await fetchIt(url)
  if (!res.ok) throw new Error(`${url} answered HTTP ${res.status}`)
  return res
}

async function main() {
  const root = path.join(__dirname, '..')
  const file = path.join(root, 'lint/tools.txt')
  const { text, changes, major } = await update(fs.readFileSync(file, 'utf8'))
  if (!changes.length) return
  const versionFile = path.join(root, 'VERSION')
  const version = nextVersion(fs.readFileSync(versionFile, 'utf8'), major)
  fs.writeFileSync(file, text)
  fs.writeFileSync(versionFile, version)
  console.log(changes.join('\n'))
}

module.exports = { update, nextVersion, moved }
if (require.main === module) main().catch((error) => { console.error(`::error::${error.message}`); process.exit(1) })
