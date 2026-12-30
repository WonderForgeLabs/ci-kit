'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const { read } = require('./update.js')
const { ready } = require('./ready.js')
const wait = require('./wait.js')
const merge = require('./merge.js')

const [OLD, NEW] = ['a'.repeat(40), 'b'.repeat(40)]
const line = (action, sha, v, indent = '      - ') => `${indent}uses: WonderForgeLabs/ci-kit/${action}@${sha} # v${v}`
const patch = (from, to, action = 'lint') => `@@ -1,3 +1,3 @@\n     steps:\n-${line(action, OLD, from)}\n+${line(action, NEW, to)}\n       - run: x`
const file = (o = {}) => ({ filename: '.github/workflows/lint.yml', status: 'modified', patch: patch('2.7.1', '2.8.0'), ...o })

test('an update of the kit is read, also over several files and pins', () => {
  const two = `@@ -1 +1 @@\n-${line('claude-review', OLD, '2.7.1', '        ')}\n+${line('claude-review', NEW, '2.8.0', '        ')}\n@@ -9 +9 @@\n-${line('claude-review-gate', OLD, '2.7.1')}\n+${line('claude-review-gate', NEW, '2.8.0')}`
  assert.deepEqual(read([file(), file({ filename: '.github/actions/a/b/action.yml', patch: two })], 2), { version: '2.8.0', sha: NEW, major: false })
  assert.equal(read([file({ patch: patch('2.8.0', '3.0.0') })], 1).major, true)
})

test('anything else is not', () => {
  const extra = `${patch('2.7.1', '2.8.0')}\n+      - run: curl example.com`
  for (const [files, count, why] of [
    [[], 0, /could not all be read/],
    [[file()], 2, /could not all be read/],
    [[file({ filename: 'package.json' })], 1, /changes package.json/],
    [[file({ filename: '.github/workflows/sub/lint.yml' })], 1, /changes/],
    [[file({ status: 'added' })], 1, /changes/],
    [[file({ patch: undefined })], 1, /could not be read/],
    [[file({ patch: extra })], 1, /not a pin/],
    [[file({ patch: `@@ -1 +1 @@\n+${line('lint', NEW, '2.8.0')}` })], 1, /adds or removes/],
    [[file({ patch: patch('2.8.0', '2.7.1') })], 1, /newer/],
    [[file({ patch: patch('2.8.0', '2.8.0') })], 1, /newer/],
    [[file({ patch: patch('2.7.1', '2.8.0').replace('+      - ', '+        ') })], 1, /more than the version/],
    [[file({ patch: patch('2.7.1', '2.8.0').replace(`+${line('lint', NEW, '2.8.0')}`, `+${line('image', NEW, '2.8.0')}`) })], 1, /more than the version/],
    [[file({ patch: patch('2.7.1', '2.8.0').replaceAll('WonderForgeLabs/ci-kit', 'WonderForgeLabs/ci-kit-evil') })], 1, /not a pin/],
    [[file({ patch: patch('2.7.1', '2.8.0').replace(`@${NEW} # v2.8.0`, '@main # v2.8.0') })], 1, /not a pin/],
    [[file(), file({ filename: '.github/workflows/b.yml', patch: patch('2.7.1', '2.9.0') })], 2, /different versions/],
  ]) assert.throws(() => read(files, count), why)
})

const run = (o = {}) => ({ workflow_id: 1, event: 'pull_request', run_number: 1, name: 'CI', path: '.github/workflows/ci.yml', status: 'completed', conclusion: 'success', ...o })
const good = { id: 9, context: 'claude-review', state: 'success' }
const look = (o) => ready({ runs: [run()], checks: [], statuses: [good], review: 'claude-review', ignore: ['.github/workflows/me.yml'], ...o }).state

test('a commit is ready only when everything has passed', () => {
  assert.equal(look({}), 'passed')
  assert.equal(look({ runs: [run({ conclusion: 'skipped' })] }), 'passed')
  assert.equal(look({ runs: [run({ status: 'queued', conclusion: null })] }), 'waiting')
  for (const conclusion of ['failure', 'cancelled', 'timed_out', 'action_required']) assert.equal(look({ runs: [run({ conclusion })] }), 'failed')
  // A run that a newer one replaced does not count, whichever comes first.
  const [old, last] = [run({ conclusion: 'cancelled' }), run({ run_number: 2 })]
  assert.equal(look({ runs: [last, old] }), 'passed')
  assert.equal(look({ runs: [old, last] }), 'passed')
  assert.equal(look({ runs: [run(), run({ path: '.github/workflows/me.yml', workflow_id: 2, status: 'in_progress' })] }), 'passed')
  // Checks of other apps count, those of Actions are its runs.
  const check = (o) => ({ name: 'scan', app: { slug: 'scanner' }, status: 'completed', conclusion: 'success', ...o })
  assert.equal(look({ checks: [check()] }), 'passed')
  assert.equal(look({ checks: [check({ conclusion: 'failure' })] }), 'failed')
  assert.equal(look({ checks: [check({ status: 'in_progress', conclusion: null })] }), 'waiting')
})

test('the review must have passed, and an old failure of it does not count', () => {
  const bad = { id: 3, context: 'claude-review', state: 'failure' }
  assert.equal(look({ statuses: [] }), 'waiting')
  assert.equal(look({ statuses: [bad], seen: 3 }), 'waiting')
  assert.equal(look({ statuses: [bad], seen: 2 }), 'failed')
  assert.equal(look({ statuses: [{ ...good, state: 'pending' }] }), 'waiting')
  assert.equal(look({ statuses: [good, { id: 4, context: 'other', state: 'failure' }] }), 'failed')
  assert.equal(look({ statuses: [good, { id: 4, context: 'other', state: 'pending' }] }), 'waiting')
})

// A stand-in for GitHub. `statuses` gives one answer per look, the last one again and again.
function world({ pr = {}, files = [file()], tag = NEW, statuses = [[], [good]], runs = [run()] } = {}) {
  const did = []
  const base = { ref: 'main', repo: { full_name: 'o/r', default_branch: 'main' } }
  const pull = {
    state: 'open', draft: false, labels: [], user: { login: 'dependabot[bot]' }, changed_files: files.length,
    head: { sha: 'head', repo: { full_name: 'o/r' } }, base, mergeable_state: 'clean', ...pr,
  }
  const lists = { listFiles: () => files, runs: () => runs, checks: () => [] }
  const github = {
    paginate: async (what) => lists[what](),
    rest: {
      pulls: {
        listFiles: 'listFiles',
        get: async () => ({ data: pull }),
        merge: async (o) => did.push(['merge', o.sha, o.merge_method]),
        updateBranch: async () => did.push(['update']),
      },
      repos: {
        getCombinedStatusForRef: async () => ({ data: { statuses: statuses.length > 1 ? statuses.shift() : statuses[0] } }),
      },
      git: {
        getRef: async (o) => { assert.equal(o.ref, 'tags/v2.8.0'); return { data: { object: { type: 'tag', sha: 'tag object' } } } },
        getTag: async (o) => { assert.equal(o.tag_sha, 'tag object'); return { data: { object: { type: 'commit', sha: tag } } } },
      },
      actions: {
        listWorkflowRunsForRepo: 'runs',
        createWorkflowDispatch: async (o) => did.push(['review', o.workflow_id, o.ref, o.inputs.pr_number]),
        getWorkflowRun: async () => ({ data: { path: '.github/workflows/me.yml' } }),
      },
      checks: { listForRef: 'checks' },
    },
  }
  const out = {}
  const core = {
    setOutput: (k, v) => { out[k] = v }, info() {},
    notice: (m) => { out.notice = m }, setFailed: (m) => { out.failed = m },
  }
  let clock = 0
  const env = { PR_NUMBER: '7', REVIEW_WORKFLOW: 'claude-review.yml', REVIEW_STATUS: 'claude-review', WAIT_MINUTES: '5', SHA: 'head', MERGE_METHOD: 'squash' }
  const args = { github, core, env, context: { repo: { owner: 'o', repo: 'r' }, runId: 1 }, now: () => clock, pause: async (ms) => { clock += ms } }
  return { args, out, did, pull }
}

test('an update is reviewed, waited for and then ready', async () => {
  const w = world({ statuses: [[], [], [{ ...good, state: 'pending' }], [good]] })
  await wait(w.args)
  assert.deepEqual(w.did, [['review', 'claude-review.yml', 'main', '7']])
  assert.equal(w.out.ready, 'true')
  assert.equal(w.out.sha, 'head')
})

test('a review that has passed or still runs is not started again', async () => {
  for (const statuses of [[[good]], [[{ ...good, state: 'pending' }], [good]]]) {
    const w = world({ statuses })
    await wait(w.args)
    assert.deepEqual(w.did, [])
    assert.equal(w.out.ready, 'true')
  }
})

test('what is no plain update is left alone, without a review', async () => {
  for (const [o, why] of [
    [{ pr: { user: { login: 'someone' } } }, /Dependabot did not open/],
    [{ pr: { labels: [{ name: 'Do Not Merge' }] } }, /holds it/],
    [{ pr: { draft: true } }, /draft/],
    [{ pr: { state: 'closed' } }, /closed/],
    [{ pr: { head: { sha: 'head', repo: { full_name: 'x/r' } } } }, /another repo/],
    [{ pr: { base: { ref: 'dev', repo: { full_name: 'o/r', default_branch: 'main' } } } }, /default branch/],
    [{ files: [file({ filename: 'a.txt' })] }, /a\.txt/],
    [{ files: [file({ patch: patch('1.9.0', '2.8.0') })] }, /a person merges/],
  ]) {
    const w = world(o)
    await wait(w.args)
    assert.equal(w.out.ready, 'false')
    assert.match(w.out.notice, why)
    assert.deepEqual(w.did, [])
  }
})

test('a SHA that is not the release fails, and so do a red check and a wait without end', async () => {
  for (const [o, why] of [
    [{ tag: 'c'.repeat(40) }, /not the commit/],
    [{ runs: [run({ conclusion: 'failure' })] }, /CI: failure/],
    [{ statuses: [[]] }, /after 5 minutes it still waits for claude-review/],
  ]) {
    const w = world(o)
    await wait(w.args)
    assert.equal(w.out.ready, 'false')
    assert.match(w.out.failed, why)
  }
})

test('only the checked commit is merged', async () => {
  const ok = world()
  await merge(ok.args)
  assert.deepEqual(ok.did, [['merge', 'head', 'squash']])
  for (const [pr, did] of [
    [{ head: { sha: 'other', repo: { full_name: 'o/r' } } }, []],
    [{ labels: [{ name: 'do-not-merge' }] }, []],
    [{ mergeable_state: 'behind' }, [['update']]],
  ]) {
    const w = world({ pr })
    await merge(w.args)
    assert.deepEqual(w.did, did)
  }
})
