// Checks the update, starts its review and waits until every check is done.
'use strict'
const { KIT, read } = require('./update.js')
const { ready } = require('./ready.js')
const { AUTHOR, stop } = require('./pull.js')

const [owner, repo] = KIT.split('/')
const sleep = (ms) => new Promise((done) => setTimeout(done, ms))

module.exports = async ({ github, context, core, env = process.env, pause = sleep, now = Date.now }) => {
  const here = context.repo
  const minutes = Number(env.WAIT_MINUTES)
  if (!(minutes >= 0)) return core.setFailed(`merge-updates: wait-minutes is no number: ${env.WAIT_MINUTES}`)
  let pull_number = Number(env.PR_NUMBER)
  if (!pull_number) {
    const pulls = await github.paginate(github.rest.pulls.list, { ...here, state: 'open', per_page: 100 })
    // The branch is named after the Dependabot group, or after the action.
    pull_number = pulls.find((p) => p.user.login === AUTHOR && p.head.ref.includes(repo))?.number
    if (!pull_number) return core.notice('merge-updates: there is no open update of the kit.')
  }
  core.setOutput('pr-number', String(pull_number))
  const leave = (why) => {
    core.notice(`merge-updates: #${pull_number} is left alone: ${why}.`)
    core.setOutput('ready', 'false')
  }
  const get = async () => (await github.rest.pulls.get({ ...here, pull_number })).data

  const hold = env.HOLD_LABELS
  const pr = await get()
  const sha = pr.head.sha
  const why = stop(pr, { hold })
  if (why) return leave(why)

  let update
  try {
    const files = await github.paginate(github.rest.pulls.listFiles, { ...here, pull_number, per_page: 100 })
    update = read(files, pr.changed_files)
  } catch (e) {
    return leave(e.message)
  }
  if (update.major) return leave(`v${update.version} is a new major version, which a person merges`)
  // The version comment is only text. The SHA must be the commit of that release.
  let released
  try {
    let { object } = (await github.rest.git.getRef({ owner, repo, ref: `tags/v${update.version}` })).data
    if (object.type === 'tag') ({ object } = (await github.rest.git.getTag({ owner, repo, tag_sha: object.sha })).data)
    released = object.sha
  } catch (e) {
    core.warning(`merge-updates: could not read v${update.version} of ${KIT}: ${e.message}`)
  }
  if (released !== update.sha) {
    core.setOutput('ready', 'false')
    return core.setFailed(`merge-updates: ${update.sha} is not the commit of ${KIT} v${update.version}. Do not merge this.`)
  }

  const status = env.REVIEW_STATUS
  const reviewPath = `.github/workflows/${env.REVIEW_WORKFLOW}`
  const events = new Map()
  // True for a status that a started run of the review wrote, not a pull request event's.
  const started = async ({ target_url }) => {
    const run_id = Number(/\/actions\/runs\/(\d+)/.exec(target_url || '')?.[1])
    if (!run_id) return false
    if (!events.has(run_id)) {
      const { data } = await github.rest.actions.getWorkflowRun({ ...here, run_id })
      events.set(run_id, data.event === 'workflow_dispatch' && data.path === reviewPath)
    }
    return events.get(run_id)
  }
  const look = async () => {
    const statuses = await github.paginate(github.rest.repos.listCommitStatusesForRef, { ...here, ref: sha, per_page: 100 })
    for (const s of statuses) if (s.context === status && await started(s)) return { statuses, review: s }
    return { statuses }
  }
  const { review: old } = await look()
  if (!['success', 'pending'].includes(old?.state)) {
    // From the default branch: Dependabot's own pull request event gets no secrets, and
    // the review refuses a pull request that changes the workflow that it runs from.
    await github.rest.actions.createWorkflowDispatch({
      ...here, workflow_id: env.REVIEW_WORKFLOW, ref: pr.base.ref, inputs: { pr_number: String(pull_number) },
    })
    core.info(`Started the review of #${pull_number}.`)
  }

  const own = (await github.rest.actions.getWorkflowRun({ ...here, run_id: context.runId })).data.path
  const ignore = [own, reviewPath]
  const end = now() + minutes * 60_000
  for (;;) {
    const why = stop(await get(), { hold, sha })
    if (why) return leave(why)
    const [runs, checks, { statuses, review }] = await Promise.all([
      github.paginate(github.rest.actions.listWorkflowRunsForRepo, { ...here, head_sha: sha, per_page: 100 }),
      github.paginate(github.rest.checks.listForRef, { ...here, ref: sha, per_page: 100 }),
      look(),
    ])
    const result = ready({ runs, checks, statuses, context: status, review, seen: old?.id, ignore })
    if (result.state === 'passed') break
    if (result.state === 'failed') {
      core.setOutput('ready', 'false')
      return core.setFailed(`merge-updates: #${pull_number} stays open: ${result.why}.`)
    }
    if (now() >= end) {
      core.setOutput('ready', 'false')
      return core.setFailed(`merge-updates: #${pull_number} stays open: after ${env.WAIT_MINUTES} minutes it still waits for ${result.why}.`)
    }
    core.info(`Waiting for ${result.why}.`)
    await pause(30_000)
  }
  core.setOutput('sha', sha)
  core.setOutput('ready', 'true')
}
