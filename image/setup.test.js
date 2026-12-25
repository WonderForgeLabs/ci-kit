'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const { setup } = require('./setup.js')
const at = (IMAGE, env = {}) => setup({ IMAGE, GITHUB_ACTOR: 'me', GITHUB_REPOSITORY_OWNER: 'WonderForgeLabs', GITHUB_EVENT_NAME: 'push', PUSH: 'true', ...env })

test('image names', () => {
  assert.equal(at('Forge-API').image, 'ghcr.io/wonderforgelabs/forge-api')
  assert.equal(at('a/b').image, 'ghcr.io/wonderforgelabs/a/b')
  assert.equal(at('ghcr.io/x/y').image, 'ghcr.io/x/y')
  assert.equal(at('localhost:5000/y').image, 'localhost:5000/y')
  for (const bad of ['', 'a b', 'x:v1', 'ghcr.io/x/y:v1', 'x@sha256:0', 'a\nb', '../x']) assert.throws(() => at(bad), /not an image name/, bad)
})
test('the login', () => {
  const login = (...a) => { const r = at(...a); return [r.ghcr, r.login.registry, r.login.username, r.login.password] }
  assert.deepEqual(login('x'), [true, 'ghcr.io', 'me', ''])
  assert.deepEqual(login('docker.io/x/y'), [false, 'docker.io', '', ''], 'the GitHub token goes to no other registry')
  assert.deepEqual(login('x', { CONFIG: 'login: {registry: evil.example}' })[0], false)
  assert.equal(login('docker.io/x/y', { CONFIG: 'login: {username: u, password: p}' })[3], 'p')
})
test('whether to sign in', () => {
  const signIn = (...a) => at(...a)['sign-in']
  const ecr = '1.dkr.ecr.us-east-1.amazonaws.com/x'
  assert.equal(signIn('x'), true)
  assert.equal(signIn(ecr), true, 'with the AWS credentials of an earlier step')
  assert.equal(signIn('public.ecr.aws/a/x'), true)
  assert.equal(signIn(ecr, { PUSH: 'false' }), false, 'a build alone may have no AWS credentials')
  assert.equal(signIn(ecr, { PUSH: 'false', CONFIG: 'login: {ecr: true}' }), true)
  assert.equal(signIn(ecr, { CONFIG: 'login: {ecr: false}' }), false)
  assert.equal(signIn('x', { PUSH: 'false' }), true, 'the base image can be private')
  assert.equal(signIn('docker.io/x/y'), false, 'an earlier step can have signed in')
  assert.equal(signIn('docker.io/x/y', { CONFIG: 'login: {username: u, password: p}' }), true)
  assert.equal(signIn('docker.io/x/y', { CONFIG: 'login: {registry-auth: "- registry: docker.io"}' }), true)
  assert.equal(signIn('r.example/x', { CONFIG: 'login: {ecr: true}' }), true)
})
test('tags', () => {
  assert.match(at('x').metadata.tags, /value=latest/)
  assert.doesNotMatch(at('x', { GITHUB_EVENT_NAME: 'workflow_dispatch' }).metadata.tags, /value=latest/)
  assert.equal(at('x', { CONFIG: 'metadata: {tags: type=sha}' }).metadata.tags, 'type=sha')
})
test('config', () => {
  const { build } = at('x', { CONFIG: 'build:\n  file: a/Dockerfile\n  build-args: |\n    A=1\n    B=2\n' })
  assert.deepEqual([build.context, build.file, build['build-args']], ['.', 'a/Dockerfile', 'A=1\nB=2\n'])
  assert.throws(() => at('x', { CONFIG: 'build: {push: true}' }), /use the input push/)
  assert.throws(() => at('x', { CONFIG: 'cosign: {}' }), /no step "cosign"/)
})
