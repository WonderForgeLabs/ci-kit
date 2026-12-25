// Decides which linters run, and on which files. Outputs:
//   run                  {"<linter>": true|false}
//   <linter>             its options from `config`, as JSON
//   dir                  holds <linter>.files, a NUL-separated list, for each linter
//   markdown_config      the base config for markdownlint-cli2
//
// Only files that git tracks are linted, so a build's output or an installed
// package never is.
'use strict'
const { execFileSync } = require('node:child_process')
const fs = require('node:fs')
const path = require('node:path')
const config = require('../lib/config.js')
const paths = require('../lib/paths.js')
const steps = require('./steps.js')
const FILE = '.github/ci-paths.yml'

const KINDS = {
  actionlint: (f) => /^\.github\/workflows\/[^/]+\.ya?ml$/.test(f),
  shellcheck: (f, firstLine) => /\.(sh|bash|dash|ksh|bats)$/.test(f) ||
    (!path.extname(f) && /^#!.*\b(ba|da|k)?sh\b/.test(firstLine())),
  yamllint: (f) => /\.ya?ml$/.test(f) || /(^|\/)\.yamllint$/.test(f),
  markdownlint: (f) => /\.(md|markdown)$/.test(f),
  hadolint: (f) => /(^|\/)(Dockerfile|Containerfile)(\.[^/]*)?$|\.(Dockerfile|dockerfile)$/.test(f) && !/\.(dockerignore|md|lock|json|ya?ml|txt)$/.test(f)
}
const MARKDOWN = /^\.markdownlint(-cli2)?\.(jsonc|json|yaml|yml|cjs|mjs)$/

function plan({ LINTERS = '', PATHS = '', CONFIG = '' }, cwd = process.cwd()) {
  const options = config.read(CONFIG, steps)
  const wanted = LINTERS.split(/[\s,]+/).filter(Boolean)
  if (!wanted.length) throw new Error('linters names no linter')
  for (const name of wanted) {
    if (!Object.hasOwn(KINDS, name)) throw new Error(`there is no linter "${name}". There are: ${Object.keys(KINDS).join(', ')}`)
  }
  const given = Object.entries(options).filter(([n, o]) => !wanted.includes(n) && o.args).map(([n]) => n)
  if (given.length) throw new Error(`config has options for ${given.join(', ')}, which linters does not name`)

  const at = (f) => path.join(cwd, f)
  const load = () => (fs.existsSync(at(FILE)) ? fs.readFileSync(at(FILE), 'utf8') : null)
  const included = paths.fromInput(PATHS, FILE, load)
  // Mode 100…: a file. A symbolic link's target is listed by itself if it is tracked.
  const tracked = execFileSync('git', ['ls-files', '-s', '-z'], { cwd, encoding: 'utf8', maxBuffer: 1 << 28 })
    .split('\0').filter((l) => l.startsWith('100')).map((l) => l.slice(l.indexOf('\t') + 1))
    .filter((f) => included(f) && fs.existsSync(at(f)))
  const files = Object.fromEntries(Object.entries(KINDS).map(([name, is]) =>
    [name, wanted.includes(name) ? tracked.filter((f) => is(f, () => firstLine(at(f)))) : []]))

  // With --config, this is only the base: a config file in the repo goes on top. So
  // the kit's rules are left out when the repo has its own.
  const markdown = { globs: files.markdownlint.map(literalGlob) }
  if (!hasMarkdownConfig(cwd)) markdown.config = JSON.parse(fs.readFileSync(path.join(__dirname, 'defaults/markdownlint.json'), 'utf8'))
  return { options, files, markdown }
}

// A glob for exactly this file. markdownlint-cli2 also has `:<file>`, but the repo's
// own `ignores` do not count for that form, so it is only for names that need it.
function literalGlob(file) {
  return /^:|[*?\\]/.test(file) ? `:${file}` : file.replace(/[[\]{}()!+@|#^$]/g, '\\$&')
}

function hasMarkdownConfig(cwd) {
  return fs.readdirSync(cwd).some((f) => MARKDOWN.test(f))
}

function firstLine(file) {
  const fd = fs.openSync(file, 'r')
  try {
    const buffer = Buffer.alloc(120)
    return buffer.toString('utf8', 0, fs.readSync(fd, buffer)).split('\n')[0]
  } finally {
    fs.closeSync(fd)
  }
}

module.exports = async ({ core }) => {
  try {
    const { options, files, markdown } = plan(process.env)
    const dir = fs.mkdtempSync(path.join(process.env.RUNNER_TEMP, 'ci-kit-lint-'))
    for (const [name, list] of Object.entries(files)) {
      fs.writeFileSync(path.join(dir, `${name}.files`), list.map((f) => `${f}\0`).join(''))
      core.setOutput(name, JSON.stringify(options[name]))
      core.info(`${name}: ${list.length} files`)
    }
    const markdownConfig = path.join(dir, '.markdownlint-cli2.jsonc')
    fs.writeFileSync(markdownConfig, JSON.stringify(markdown))
    core.setOutput('markdown_config', markdownConfig)
    core.setOutput('dir', dir)
    core.setOutput('run', JSON.stringify(Object.fromEntries(Object.entries(files).map(([n, l]) => [n, l.length > 0]))))
  } catch (e) {
    core.setFailed(`lint: ${e.message}`)
  }
}
module.exports.plan = plan
