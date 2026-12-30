// Checks the update, starts its review and waits until every check is done.
'use strict'
const { KIT, read } = require('./update.js')
const { ready } = require('./ready.js')
const { stop } = require('./pull.js')

const [owner, repo] = KIT.split('/')
const sleep = (ms) => new Promise((done) => setTimeout(done, ms))

module.exports = async ({ github, context, core, env = process.env, pause = sleep, now = Date.now }) => {
  const here = context.repo
  const pull_number = Number(env.PR_NUMBER)
  const leave = (why) => {
    core.notice(`merge-updates: #${pull_number} is left alone: ${why}.`)
    core.setOutput('ready', 'false')
  }
  const get = async () => (await github.rest.pulls.get({ ...here, pull_number })).data

  const pr = await get()
  const sha = pr.head.sha
  const why = stop(pr)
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
  let { object } = (await github.rest.git.getRef({ owner, repo, ref: `tags/v${update.version}` })).data
  if (object.type === 'tag') ({ object } = (await github.rest.git.getTag({ owner, repo, tag_sha: object.sha })).data)
  if (object.sha !== update.sha) {
    core.setOutput('ready', 'false')
    return core.setFailed(`merge-updates: ${update.sha} is not the commit of ${KIT} v${update.version}. Do not merge this.`)
  }

  const statusesOf = async () =>
    (await github.rest.repos.getCombinedStatusForRef({ ...here, ref: sha, per_page: 100 })).data.statuses
  const review = env.REVIEW_STATUS
  const old = (await statusesOf()).find((s) => s.context === review)
  if (!['success', 'pending'].includes(old?.state)) {
    // From the default branch: Dependabot's own pull request event gets no secrets, and
    // the review refuses a pull request that changes the workflow that it runs from.
    await github.rest.actions.createWorkflowDispatch({
      ...here, workflow_id: env.REVIEW_WORKFLOW, ref: pr.base.ref, inputs: { pr_number: String(pull_number) },
    })
    core.info(`Started the review of #${pull_number}.`)
  }

  const own = (await github.rest.actions.getWorkflowRun({ ...here, run_id: context.runId })).data.path
  const ignore = [own, `.github/workflows/${env.REVIEW_WORKFLOW}`]
  const end = now() + Number(env.WAIT_MINUTES) * 60_000
  for (;;) {
    const why = stop(await get(), { sha })
    if (why) return leave(why)
    const [runs, checks, statuses] = await Promise.all([
      github.paginate(github.rest.actions.listWorkflowRunsForRepo, { ...here, head_sha: sha, per_page: 100 }),
      github.paginate(github.rest.checks.listForRef, { ...here, ref: sha, per_page: 100 }),
      statusesOf(),
    ])
    const result = ready({ runs, checks, statuses, review, seen: old?.id, ignore })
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
