'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const { compile, fromInput } = require('./paths.js')
const config = require('./config.js')

// The examples of GitHub's "Patterns to match file paths" and its filter cheat sheet.
test("globs follow GitHub's documented examples", () => {
  for (const [patterns, yes, no] of [
    [['*'], ['README.md', 'server.rb'], ['docs/a.md']],
    [['*.jsx?'], ['page.js', 'page.jsx'], ['page.ts', 'a/page.js']],
    [['**'], ['all/the/files.md'], []],
    [['*.js'], ['app.js', 'index.js'], ['js/index.js']],
    [['**.js'], ['index.js', 'js/index.js', 'src/js/app.js'], ['a.jsx']],
    [['docs/*'], ['docs/README.md', 'docs/file.txt'], ['docs/a/b.md']],
    [['docs/**'], ['docs/README.md', 'docs/mona/octocat.txt'], ['mydocs/a', 'a/docs/b']],
    [['docs/**/*.md'], ['docs/README.md', 'docs/mona/hello-world.md', 'docs/a/markdown/file.md'], ['docs/a.txt']],
    [['**/docs/**'], ['docs/hello.md', 'dir/docs/my-file.txt', 'space/docs/plan/space.doc'], ['mydocs/a']],
    [['**/README.md'], ['README.md', 'js/README.md'], ['MYREADME.md']],
    [['**/*src/**'], ['a/src/app.js', 'my-src/code/js/app.js'], ['src-a/b']],
    [['**/*-post.md'], ['my-post.md', 'path/their-post.md'], ['post.md']],
    [['**/migrate-*.sql'], ['migrate-10909.sql', 'db/migrate-v1.0.sql', 'db/sept/migrate-v1.sql'], ['migrate.sql']],
    [['*.md', '!README.md'], ['hello.md'], ['README.md', 'docs/hello.md']],
    [['*.md', '!README.md', 'README*'], ['hello.md', 'README.md', 'README.doc'], []],
    [['v[12].[0-9]+.[0-9]+'], ['v1.10.1', 'v2.0.0'], ['v3.0.0', 'v1x0.0']]
  ]) {
    const match = compile(patterns)
    for (const p of yes) assert.equal(match(p), true, `${patterns} should match ${p}`)
    for (const p of no) assert.equal(match(p), false, `${patterns} should not match ${p}`)
  }
})

test('more than GitHub: regular expressions, only excludes, nested lists', () => {
  assert.equal(compile(['re:^src/.+\\.go$'])('src/a/b.go'), true)
  assert.equal(compile(['src/**', '!re:_test\\.go$'])('src/a_test.go'), false)
  assert.equal(compile(['!vendor/**'])('src/a.go'), true)
  assert.equal(compile(['!vendor/**'])('vendor/a.go'), false)
  assert.equal(compile([['a/**', ['b/**']], '!a/x'])('b/1'), true)
  assert.equal(compile(['a.b(c)/$x'])('a.b(c)/$x'), true)
  assert.equal(compile(['a.b'])('axb'), false)
  assert.equal(compile(['\\*.md'])('*.md'), true)
  assert.equal(compile(['src/**'])('src/a\nb'), true)
})

test('a bad pattern throws', () => {
  for (const p of ['', '!', '?a', '*?', '[ab', '[a/b]', 'a\\', 're:(', { a: 1 }]) assert.throws(() => compile([p]), undefined, String(p))
  assert.throws(() => compile([]))
})

test('the paths input', () => {
  const file = 'web: [web/**]\n"on": [x]'
  const at = (input, text = file) => fromInput(input, 'f.yml', () => text)
  assert.equal(at('')('anything'), true)
  assert.equal(at(' web \n')('web/a'), true)
  assert.equal(at('web')('api/a'), false)
  assert.equal(at('# note\nsrc/**\n!src/gen/**')('src/gen/a'), false)
  assert.equal(at('./x')('web/a'), false)
  assert.throws(() => at('nope'), /no filter "nope"/)
  assert.throws(() => at('web', null), /there is no f\.yml/)
})

test('the config input', () => {
  const steps = { review: { action: 'anthropics/claude-code-action', kit: { prompt: 'the kit writes it' } } }
  const read = (t) => config.read(t, steps).review
  const plain = read('')
  assert.equal('prompt' in plain, false)
  assert.equal(plain.trigger_phrase, '@claude', "the wrapped action's own default")
  assert.deepEqual(read('review:'), plain)
  const set = read('review:\n  show_full_output: yes\n  base_branch: 1.10\n  claude_args: |\n    --max-turns 60\n    # not a comment, $(kept) as it is\n')
  assert.equal(set.show_full_output, 'yes')
  assert.equal(set.base_branch, '1.10')
  assert.equal(set.claude_args, '--max-turns 60\n# not a comment, $(kept) as it is\n')
  for (const [text, message] of [
    ['reviews: {}', /no step "reviews"/],
    ['review: {max_turns: 1}', /no option "max_turns"/],
    ['review: {prompt: hi}', /cannot be set here: the kit writes it/],
    ['review: {plugins: [a, b]}', /must be one value/],
    ['review: text', /must map/],
    ['- review', /must map/],
    ['review: {', /not valid YAML/],
    ['review: {constructor: x}', /no option/],
    ['__proto__: {}', /no step/]
  ]) assert.throws(() => read(text), message, text)
})
