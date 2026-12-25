// Reads `config` for the image action and works out the kit's defaults. Outputs
// each step's options as JSON, and `image` in lower case, as registries want it.
'use strict'
const config = require('../lib/config.js')
const steps = require('./steps.js')
const GHCR = 'ghcr.io'

function setup({ IMAGE = '', CONFIG = '', GITHUB_ACTOR: actor = '', GITHUB_REPOSITORY_OWNER: owner = '', GITHUB_EVENT_NAME: event = '', PUSH: push = '' }) {
  let image = IMAGE.trim().toLowerCase()
  // The part before the first slash is a registry only with a dot, a port or localhost.
  const first = image.split('/')[0]
  if (!image.includes('/') || !/[.:]|^localhost$/.test(first)) image = `${GHCR}/${owner.toLowerCase()}/${image}`
  if (!/^[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:\d+)?(\/[a-z0-9]+([._-]+[a-z0-9]+)*)+$/.test(image)) throw new Error(`"${IMAGE}" is not an image name. Leave out the tag`)
  const registry = image.split('/')[0]
  const defaults = {
    login: { registry, username: registry === GHCR ? actor : '' },
    metadata: {
      flavor: 'latest=false',
      // `latest` follows pushes to the default branch, not a build by hand of an old commit.
      tags: ['type=sha,format=short', 'type=semver,pattern={{version}}',
        ...(event === 'push' ? ['type=raw,value=latest,enable={{is_default_branch}}'] : [])].join('\n')
    },
    // Without a context, build-push-action clones the repo again and misses files
    // that earlier steps made.
    build: { context: '.' }
  }
  const withDefaults = Object.fromEntries(Object.entries(steps).map(([n, s]) => [n, { ...s, defaults: defaults[n] }]))
  const options = config.read(CONFIG, withDefaults)
  const { login } = options
  // The token goes to GitHub's own registry and to no other.
  const ghcr = login.registry === GHCR
  // login-action needs no password for ECR: it uses the AWS credentials in the
  // environment, which a build without a push may not have. For any other registry, a
  // step before this one can have signed in.
  const ecr = login.ecr === 'true' || (push === 'true' && login.ecr !== 'false' && /^public\.ecr\.aws$|\.dkr[.-]ecr(-fips)?\.[a-z0-9-]+\.(amazonaws\.com(\.cn)?|on\.aws)$/.test(login.registry))
  return { image, ghcr, 'sign-in': Boolean(ghcr || ecr || login.password || login['registry-auth']), ...options }
}

module.exports = async ({ core }) => {
  try {
    const { image, ghcr, 'sign-in': signIn, ...options } = setup(process.env)
    core.setOutput('image', image)
    core.setOutput('ghcr', String(ghcr))
    core.setOutput('sign-in', String(signIn))
    for (const [name, values] of Object.entries(options)) core.setOutput(name, JSON.stringify(values))
  } catch (e) {
    core.setFailed(`image: ${e.message}`)
  }
}
module.exports.setup = setup
