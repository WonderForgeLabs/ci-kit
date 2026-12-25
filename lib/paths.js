// Path filters: which paths in a repo are included, and which are not.
//
// A filter is a list of patterns. A pattern is
//   docs/**         a glob, with the same rules as `paths:` in a GitHub workflow
//   !**/vendor/**   the same, but it excludes
//   re:^src/.+\.go$ a JavaScript regular expression; `!re:` excludes
//
// Patterns are read in order and the last one that matches a path decides, as in
// GitHub's `paths:`. A list with only `!` patterns starts from every path.
//
// Every mistake throws. A filter that cannot be read must never mean "no match".
'use strict'
const yaml = require('./js-yaml.min.js')

const NAME = /^[A-Za-z_][A-Za-z0-9_-]*$/

// GitHub's rules: `*` is any run without a slash, `**` any run, `?` and `+`
// repeat the character before them, `[]` is a set, `\` escapes. `**/` can also
// stand for no directory at all.
function globSource(glob) {
  let out = ''
  let last = '' // the last thing written, which `?` and `+` can repeat
  const add = (s) => { out += s; last = s }
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i]
    if (c === '*') {
      let stars = 1
      while (glob[i + 1] === '*') { stars++; i++ }
      const dir = stars > 1 && glob[i + 1] === '/' && (i - stars < 0 || glob[i - stars] === '/')
      if (dir) i++
      add(stars === 1 ? '[^/]*' : dir ? '(?:.*/)?' : '.*')
      last = ''
    } else if (c === '?' || c === '+') {
      if (!last) throw new Error(`"${c}" repeats the character before it, and there is none`)
      out += c
      last = ''
    } else if (c === '[') {
      const end = glob.indexOf(']', i + 2)
      if (end < 0) throw new Error('"[" has no "]"')
      const set = glob.slice(i + 1, end)
      if (!/^\^?[A-Za-z0-9._-]+$/.test(set)) throw new Error(`"[${set}]" may hold only letters, digits and ranges`)
      add(`[${set}]`)
      i = end
    } else if (c === '\\') {
      if (i + 1 === glob.length) throw new Error('"\\" has nothing after it')
      add(escape(glob[++i]))
    } else {
      add(escape(c))
    }
  }
  return `^${out}$`
}
const escape = (c) => c.replace(/[.*+?^${}()|[\]\\/]/, '\\$&')

function compilePattern(text) {
  if (typeof text !== 'string') throw new Error(`a pattern must be text, not ${JSON.stringify(text)}`)
  const include = !text.startsWith('!')
  const body = include ? text : text.slice(1)
  if (!body.trim()) throw new Error('a pattern is empty')
  // A path is a file, seen from the root of the repo, so these would never match.
  if (/^\.?\//.test(body)) throw new Error(`pattern "${text}" must not start with "/" or "./"`)
  if (!body.startsWith('re:') && body.endsWith('/')) throw new Error(`pattern "${text}" names a directory. Write "${text}**"`)
  try {
    return { include, re: new RegExp(body.startsWith('re:') ? body.slice(3) : globSource(body), 's') }
  } catch (e) {
    throw new Error(`pattern "${text}": ${e.message}`)
  }
}

// A test function for a list of patterns. A list in a list is flattened, so a
// filter can include another one through a YAML anchor.
function compile(patterns) {
  const flat = [patterns].flat(Infinity)
  if (!flat.length) throw new Error('a filter has no patterns')
  const compiled = flat.map(compilePattern)
  const start = compiled.every((p) => !p.include)
  const test = (path) => compiled.reduce((answer, p) => (p.re.test(path) ? p.include : answer), start)
  return Object.assign(test, { onlyExcludes: start })
}

// The filters file: a YAML map of name to patterns. Returns a Map of name to test.
function readFilters(text, file) {
  let data
  try {
    data = yaml.load(text, { schema: yaml.FAILSAFE_SCHEMA })
  } catch (e) {
    throw new Error(`${file} is not valid YAML: ${e.reason || e.message}`)
  }
  if (!data || typeof data !== 'object' || Array.isArray(data)) throw new Error(`${file} must map filter names to patterns`)
  const filters = new Map()
  for (const [name, patterns] of Object.entries(data)) {
    if (!NAME.test(name)) throw new Error(`${file}: "${name}" is not a filter name`)
    if (!Array.isArray(patterns)) throw new Error(`${file}: ${name} must be a list of patterns`)
    try {
      filters.set(name, compile(patterns))
    } catch (e) {
      throw new Error(`${file}: ${name}: ${e.message}`)
    }
  }
  return filters
}

// A job's `paths` input: the name of a filter in the file, or patterns, one a
// line. `load` returns the file's text, or null when the repo has no such file.
function fromInput(input, file, load) {
  const lines = input.split('\n').map((l) => l.trim()).filter((l) => l && !l.startsWith('#'))
  if (!lines.length) return () => true
  if (lines.length === 1 && NAME.test(lines[0])) {
    const text = load()
    if (text === null) throw new Error(`paths names the filter "${lines[0]}", but there is no ${file}`)
    const filter = readFilters(text, file).get(lines[0])
    if (!filter) throw new Error(`${file} has no filter "${lines[0]}". To name one file, write [${lines[0][0]}]${lines[0].slice(1)}`)
    return filter
  }
  return compile(lines)
}

module.exports = { compile, readFilters, fromInput }
