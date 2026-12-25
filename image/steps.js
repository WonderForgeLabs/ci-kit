// The steps that `config` reaches, and the options that the kit sets itself.
'use strict'
module.exports = {
  login: { action: 'docker/login-action' },
  buildx: { action: 'docker/setup-buildx-action' },
  metadata: { action: 'docker/metadata-action', kit: { images: 'use the input image', 'sep-tags': 'the kit reads one a line', 'sep-labels': 'the kit reads one a line' } },
  build: {
    action: 'docker/build-push-action',
    kit: { push: 'use the input push', tags: 'use tags under metadata' }
  }
}
