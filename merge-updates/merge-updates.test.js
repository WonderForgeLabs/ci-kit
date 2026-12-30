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
const url = (id) => `https://github.com/o/r/actions/runs/${id}`
// Run 50 is a started review, run 51 one that is over, and run 60 the one of Dependabot's own pull request event.
const good = { id: 9, context: 'claude-review', state: 'success', target_url: url(50) }
const look = (o) => ready({ runs: [run()], checks: [], statuses: [], context: 'claude-review', review: good, ignore: ['.github/workflows/me.yml'], ...o }).state

test('a commit is ready only when everything has passed', () => {
  assert.equal(look({}), 'passed')
  assert.equal(look({ runs: [run({ conclusion: 'skipped' })] }), 'passed')
  assert.equal(look({ runs: [run({ status: 'queued', conclusion: null })] }), 'waiting')
  for (const conclusion of ['failure', 'cancelled', 'timed_out', 'action_required']) assert.equal(look({ runs: [run({ conclusion })] }), 'failed')
  // A newer run that was skipped hides no failure, whichever comes first.
  const hidden = [run({ conclusion: 'failure' }), run({ run_number: 2, conclusion: 'skipped' })]
  assert.equal(look({ runs: hidden }), 'failed')
  assert.equal(look({ runs: hidden.reverse() }), 'failed')
  // A run that a newer one replaced does not count, whichever comes first.
  const [old, last] = [run({ conclusion: 'cancelled' }), run({ run_number: 2 })]
  assert.equal(look({ runs: [last, old] }), 'passed')
  assert.equal(look({ runs: [old, last] }), 'passed')
  assert.equal(look({ runs: [run(), run({ path: '.github/workflows/me.yml', workflow_id: 2, status: 'in_progress' })] }), 'passed')
  // A check that is a job is in its run. One that a job or another app wrote counts.
  const check = (o) => ({ name: 'scan', details_url: 'https://github.com/o/r/runs/5', status: 'completed', conclusion: 'success', ...o })
  assert.equal(look({ checks: [check({ details_url: `${url(4)}/job/5`, conclusion: 'cancelled' })] }), 'passed')
  assert.equal(look({ checks: [check()] }), 'passed')
  assert.equal(look({ checks: [check({ conclusion: 'failure' })] }), 'failed')
  assert.equal(look({ checks: [check({ status: 'in_progress', conclusion: null })] }), 'waiting')
})

test('the review must have passed, and only a cancelled one is waited for again', () => {
  const bad = { ...good, id: 3, state: 'failure' }
  assert.equal(look({ review: undefined }), 'waiting')
  assert.equal(look({ review: bad }), 'failed')
  assert.equal(look({ review: { ...bad, state: 'cancelled' }, seen: 3 }), 'waiting')
  assert.equal(look({ review: { ...bad, state: 'cancelled' }, seen: 2 }), 'failed')
  assert.equal(look({ review: good, seen: 3 }), 'passed')
  assert.equal(look({ review: { ...good, state: 'pending' } }), 'waiting')
  // Of the other statuses, the newest of each context counts.
  const other = (state, id) => ({ id, context: 'other', state })
  assert.equal(look({ statuses: [other('success', 5), other('failure', 4)] }), 'passed')
  assert.equal(look({ statuses: [other('failure', 5), other('success', 4)] }), 'failed')
  assert.equal(look({ statuses: [other('pending', 5)] }), 'waiting')
})

// A stand-in for GitHub. `statuses` gives one answer per look, the last one again and again.
function world({ pr = {}, files = [file()], tag = NEW, light = false, statuses = [[], [good]], runs = [run()], open = [], later } = {}) {
  const did = []
  let looks = 0
  const base = { ref: 'main', repo: { full_name: 'o/r', default_branch: 'main' } }
  const pull = {
    state: 'open', draft: false, labels: [], user: { login: 'dependabot[bot]' }, changed_files: files.length,
    head: { sha: 'head', repo: { full_name: 'o/r' } }, base, mergeable_state: 'clean', ...pr,
  }
  const next = () => (statuses.length > 1 ? statuses.shift() : statuses[0])
  const lists = { listFiles: () => files, runs: () => runs, checks: () => [], statuses: next, open: () => open }
  const github = {
    paginate: async (what) => lists[what](),
    rest: {
      pulls: {
        listFiles: 'listFiles',
        list: 'open',
        get: async () => { looks += 1; return { data: later && looks > 2 ? { ...pull, ...later } : pull } },
        merge: async (o) => did.push(['merge', o.sha, o.merge_method]),
        updateBranch: async () => did.push(['update']),
      },
      repos: {
        listCommitStatusesForRef: 'statuses',
      },
      git: {
        getRef: async (o) => {
          assert.equal(o.ref, 'tags/v2.8.0')
          if (!tag) throw new Error('Not Found')
          return { data: { object: light ? { type: 'commit', sha: tag } : { type: 'tag', sha: 'tag object' } } }
        },
        getTag: async (o) => { assert.equal(o.tag_sha, 'tag object'); return { data: { object: { type: 'commit', sha: tag } } } },
      },
      actions: {
        listWorkflowRunsForRepo: 'runs',
        createWorkflowDispatch: async (o) => did.push(['review', o.workflow_id, o.ref, o.inputs.pr_number]),
        getWorkflowRun: async ({ run_id }) => ({
          data: run_id === 1
            ? { path: '.github/workflows/me.yml', event: 'schedule' }
            : {
                path: '.github/workflows/claude-review.yml',
                event: run_id === 60 ? 'pull_request' : 'workflow_dispatch',
                status: run_id === 51 ? 'completed' : 'in_progress',
              },
        }),
      },
      checks: { listForRef: 'checks' },
    },
  }
  const out = {}
  const core = {
    setOutput: (k, v) => { out[k] = v }, info() {}, warning() {},
    notice: (m) => { out.notice = m }, setFailed: (m) => { out.failed = m },
  }
  let clock = 0
  const env = { PR_NUMBER: '7', REVIEW_WORKFLOW: 'claude-review.yml', REVIEW_STATUS: 'claude-review', WAIT_MINUTES: '5', HOLD_LABELS: 'do not merge\ndo-not-merge\nstop\n', SHA: 'head', MERGE_METHOD: 'squash' }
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

test('without a number, the open update of the kit is taken', async () => {
  const pr = (number, ref, login = 'dependabot[bot]') => ({ number, user: { login }, head: { ref } })
  const others = [pr(3, 'dependabot/npm_and_yarn/ci-kit-ui-2'), pr(4, 'ci-kit', 'someone')]
  const w = world({ open: [...others, pr(7, 'dependabot/github_actions/ci-kit-1a2b')] })
  w.args.env.PR_NUMBER = ''
  await wait(w.args)
  assert.equal(w.out['pr-number'], '7')
  assert.equal(w.out.ready, 'true')
  const none = world({ open: others })
  none.args.env.PR_NUMBER = ''
  await wait(none.args)
  assert.match(none.out.notice, /no open update/)
  assert.equal(none.out.ready, undefined)
  assert.deepEqual(none.did, [])
})

test('a review that failed is not started again', async () => {
  for (const state of ['failure', 'error']) {
    const failed = world({ statuses: [[{ ...good, state }]] })
    await wait(failed.args)
    assert.deepEqual(failed.did, [])
    assert.equal(failed.out.ready, 'false')
    assert.match(failed.out.failed, new RegExp(`claude-review: ${state}`))
  }
})

test('a cancelled review is started again, and one that is cancelled meanwhile fails', async () => {
  const left = { ...good, id: 8, state: 'pending', target_url: url(51) }
  const again = world({ statuses: [[left], [left], [left], [left], [good, left]] })
  await wait(again.args)
  assert.equal(again.did.length, 1)
  assert.equal(again.out.ready, 'true')
  const meanwhile = world({ statuses: [[], [left]] })
  await wait(meanwhile.args)
  assert.match(meanwhile.out.failed, /claude-review: cancelled/)
  // Its last status came between the two looks.
  const late = world({ statuses: [[left], [{ ...good, target_url: url(51) }, left]] })
  await wait(late.args)
  assert.deepEqual(late.did, [])
  assert.equal(late.out.ready, 'true')
})

test('a change while it waits ends the wait', async () => {
  for (const [later, why] of [
    [{ labels: [{ name: 'Stop' }] }, /'Stop' holds it/],
    [{ head: { sha: 'new', repo: { full_name: 'o/r' } } }, /newer commit/],
  ]) {
    const w = world({ statuses: [[]], later })
    await wait(w.args)
    assert.equal(w.out.ready, 'false')
    assert.match(w.out.notice, why)
  }
})

test('an input that is no number fails at once', async () => {
  for (const o of [{ WAIT_MINUTES: 'long' }, { PR_NUMBER: '7a' }]) {
    const w = world()
    Object.assign(w.args.env, o)
    await wait(w.args)
    assert.match(w.out.failed, /no number/)
    assert.deepEqual(w.did, [])
  }
})

test('a review that has passed or still runs is not started again', async () => {
  for (const statuses of [[[good]], [[{ ...good, state: 'pending' }], [good]]]) {
    const w = world({ statuses })
    await wait(w.args)
    assert.deepEqual(w.did, [])
    assert.equal(w.out.ready, 'true')
  }
})

test("a pass or a failure of Dependabot's own event is no review", async () => {
  for (const state of ['success', 'failure']) {
    const skip = { id: 20, context: 'claude-review', state, target_url: url(60) }
    // Before the start of the review, and after it.
    for (const statuses of [[[skip], [skip], [good, skip]], [[], [skip], [{ ...good, state: 'pending' }, skip], [skip, good]]]) {
      const w = world({ statuses })
      await wait(w.args)
      assert.equal(w.did.length, 1)
      assert.equal(w.out.ready, 'true')
      assert.equal(statuses.length, 1)
    }
    const never = world({ statuses: [[skip]] })
    await wait(never.args)
    assert.equal(never.out.ready, 'false')
    assert.match(never.out.failed, /still waits for claude-review/)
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
    [{ tag: 'c'.repeat(40), light: true }, /not the commit/],
    [{ tag: '' }, /not the commit/],
    [{ statuses: [[], [{ ...good, state: 'failure' }]] }, /claude-review: failure/],
    [{ runs: [run({ conclusion: 'failure' })] }, /CI: failure/],
    [{ statuses: [[]] }, /after 5 minutes it still waits for claude-review/],
  ]) {
    const w = world(o)
    await wait(w.args)
    assert.equal(w.out.ready, 'false')
    assert.match(w.out.failed, why)
  }
})

test('a release tag without a tag object counts too', async () => {
  const w = world({ light: true })
  await wait(w.args)
  assert.equal(w.out.ready, 'true')
})

test('only the checked commit is merged', async () => {
  const ok = world()
  await merge(ok.args)
  assert.deepEqual(ok.did, [['merge', 'head', 'squash']])
  for (const [pr, did] of [
    [{ head: { sha: 'other', repo: { full_name: 'o/r' } } }, []],
    [{ labels: [{ name: 'do-not-merge' }] }, []],
    [{ mergeable_state: 'behind' }, [['update']]],
    [{ mergeable_state: 'blocked' }, []],
    [{ mergeable_state: 'dirty' }, []],
    [{ mergeable_state: 'unknown' }, []],
    [{ mergeable_state: 'unstable' }, [['merge', 'head', 'squash']]],
    [{ mergeable_state: 'has_hooks' }, [['merge', 'head', 'squash']]],
  ]) {
    const w = world({ pr })
    await merge(w.args)
    assert.deepEqual(w.did, did)
  }
})
