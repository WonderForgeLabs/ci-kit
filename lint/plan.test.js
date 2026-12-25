'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const { execFileSync } = require('node:child_process')
const { plan } = require('./plan.js')

const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'plan-'))
const write = (f, text = '') => { fs.mkdirSync(path.dirname(path.join(dir, f)), { recursive: true }); fs.writeFileSync(path.join(dir, f), text) }
const ALL = 'actionlint shellcheck yamllint markdownlint hadolint'
const at = (env = {}) => plan({ LINTERS: ALL, ...env }, dir)

write('.github/workflows/ci.yml'); write('.github/workflows/sub/x.yml'); write('.github/ci-paths.yml', "mine: ['**', '!vendor/**']")
write('a b.sh'); write('bin/tool', '#!/usr/bin/env bash\n'); write('bin/other', '#!/usr/bin/env python3\n'); write('bin/fish', '#!/usr/bin/fish\n')
write('README.md'); write('vendor/x.md'); write('Dockerfile'); write('api/Dockerfile.dev'); write('web.Dockerfile'); write('Dockerfile.dockerignore'); write('Containerfile.lock'); write('gone.sh')
write('untracked.sh')
fs.symlinkSync('a b.sh', path.join(dir, 'link.sh'))
const git = (...a) => execFileSync('git', a, { cwd: dir })
git('init', '-q'); git('add', '-A'); git('rm', '-q', '--cached', 'untracked.sh'); fs.rmSync(path.join(dir, 'gone.sh'))

test('each linter gets its own kind of tracked file', () => {
  assert.deepEqual(at().files, {
    actionlint: ['.github/workflows/ci.yml'],
    shellcheck: ['a b.sh', 'bin/tool'],
    yamllint: ['.github/ci-paths.yml', '.github/workflows/ci.yml', '.github/workflows/sub/x.yml'],
    markdownlint: ['README.md', 'vendor/x.md'],
    hadolint: ['Dockerfile', 'api/Dockerfile.dev', 'web.Dockerfile']
  })
})
test('linters and paths narrow it', () => {
  const { files } = at({ LINTERS: 'markdownlint, hadolint', PATHS: 'mine' })
  assert.deepEqual([files.shellcheck, files.markdownlint, files.hadolint.length], [[], ['README.md'], 3])
  assert.deepEqual(at({ PATHS: 'bin/**' }).files.shellcheck, ['bin/tool'])
})
test("the repo's own markdown config replaces the kit's", () => {
  assert.equal(at().markdown.config.MD013, false)
  assert.deepEqual(at().markdown.globs, ['README.md', 'vendor/x.md'])
  write('a (b) [c].md'); write('d*.md'); write(':n.md'); git('add', '-A')
  assert.deepEqual(at({ PATHS: '*.md\n!README.md' }).markdown.globs, ['::n.md', 'a \\(b\\) \\[c\\].md', ':d*.md'])
  write('.markdownlint-cli2.jsonc', '{}')
  assert.equal(at().markdown.config, undefined)
})
test('config', () => {
  const { options } = at({ CONFIG: 'shellcheck:\n  args: --severity=warning' })
  assert.equal(options.shellcheck.args, '--severity=warning')
  assert.equal(options.yamllint.args, '')
  for (const [env, message] of [
    [{ CONFIG: 'shellcheck: {severity: x}' }, /this linter has no option "severity"/],
    [{ CONFIG: 'markdownlint: {globs: x}' }, /cannot be set here: use the input paths/],
    [{ CONFIG: 'markdownlint: {fix: true}' }, /thrown away/],
    [{ LINTERS: 'eslint' }, /no linter "eslint"/],
    [{ LINTERS: ' ' }, /names no linter/],
    [{ LINTERS: 'yamllint', CONFIG: 'shellcheck: {args: -x}' }, /options for shellcheck, which linters does not name/],
    [{ PATHS: 'nope' }, /no filter "nope"/]
  ]) assert.throws(() => at(env), message)
})
