// The steps that `config` reaches, and the options that the kit sets itself.
'use strict'
const registry = 'use the input registry'
module.exports = {
  node: { action: 'actions/setup-node', kit: { 'registry-url': registry } },
  install: { name: 'npm ci', inputs: { args: '' } },
  publish: { name: 'npm publish', inputs: { args: '' } }
}
