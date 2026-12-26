#!/usr/bin/env node
// Moves each linter in lint/tools.txt to its newest release, with the SHA-256 of what
// GitHub serves now, and VERSION to the next minor version. Dependabot cannot read that
// file. Prints one line for each update, and nothing when all of them are current.
'use strict'
const crypto = require('node:crypto')
const fs = require('node:fs')
const path = require('node:path')
const { get } = require('./bind.js')

const newer = (a, b) => a.localeCompare(b, 'en', { numeric: true }) > 0

// The new text of tools.txt, and what changed. fetchIt(url) answers as fetch does.
async function update(text, fetchIt = get) {
  const latest = {}
  const changes = new Set()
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
    const url = line.split(' ')[3].replaceAll(version, latest[repo])
    const body = Buffer.from(await (await ok(url, fetchIt)).arrayBuffer())
    lines.push(`${tool} ${machine} ${crypto.createHash('sha256').update(body).digest('hex')} ${url}`)
    changes.add(`${tool} ${version} to ${latest[repo]}`)
  }
  return { text: lines.join('\n'), changes: [...changes] }
}

async function ok(url, fetchIt) {
  const res = await fetchIt(url)
  if (!res.ok) throw new Error(`${url} answered HTTP ${res.status}`)
  return res
}

async function main() {
  const root = path.join(__dirname, '..')
  const file = path.join(root, 'lint/tools.txt')
  const { text, changes } = await update(fs.readFileSync(file, 'utf8'))
  if (!changes.length) return
  fs.writeFileSync(file, text)
  const [major, minor] = fs.readFileSync(path.join(root, 'VERSION'), 'utf8').trim().split('.')
  fs.writeFileSync(path.join(root, 'VERSION'), `${major}.${Number(minor) + 1}.0\n`)
  console.log(changes.join('\n'))
}

module.exports = { update }
if (require.main === module) main().catch((error) => { console.error(`::error::${error.message}`); process.exit(1) })
