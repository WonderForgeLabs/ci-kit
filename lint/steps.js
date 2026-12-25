// The steps that `config` reaches. Four are linters that the kit runs itself: their
// one option is `args`, the linter's own flags.
'use strict'
const own = { name: 'this linter', inputs: { args: '' } }
const files = 'use the input paths'
module.exports = {
  actionlint: own,
  shellcheck: own,
  yamllint: own,
  hadolint: own,
  markdownlint: {
    action: 'DavidAnson/markdownlint-cli2-action',
    kit: {
      globs: files,
      separator: files,
      fix: 'a fix in CI is thrown away, and the finding would pass',
      config: 'put a .markdownlint.jsonc or .markdownlint-cli2.jsonc file in the root of the repo',
      configPointer: 'put a .markdownlint.jsonc or .markdownlint-cli2.jsonc file in the root of the repo'
    }
  }
}
