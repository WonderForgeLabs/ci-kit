// Merges the commit that wait.js has checked, and no other.
'use strict'
const { stop } = require('./pull.js')

const sleep = (ms) => new Promise((done) => setTimeout(done, ms))

module.exports = async ({ github, context, core, env = process.env, pause = sleep }) => {
  const here = context.repo
  const pull_number = Number(env.PR_NUMBER)
  const get = async () => (await github.rest.pulls.get({ ...here, pull_number })).data
  let pr = await get()
  // GitHub works this out only when it is asked.
  for (let i = 0; i < 10 && pr.mergeable_state === 'unknown'; i++) {
    await pause(5_000)
    pr = await get()
  }
  const why = stop(pr, { sha: env.SHA })
  if (why) return core.notice(`merge-updates: #${pull_number} is left alone: ${why}.`)
  if (pr.mergeable_state === 'behind') {
    // The new commit starts this workflow again.
    await github.rest.pulls.updateBranch({ ...here, pull_number, expected_head_sha: env.SHA })
    return core.notice(`merge-updates: brought #${pull_number} up to date. Its checks run again.`)
  }
  // `unstable` is this job itself, which still runs. An app that may bypass the branch's
  // rules could merge a `blocked` one too, and must not.
  if (!['clean', 'unstable', 'has_hooks'].includes(pr.mergeable_state)) {
    return core.setFailed(`merge-updates: #${pull_number} stays open: GitHub calls it '${pr.mergeable_state}'.`)
  }
  await github.rest.pulls.merge({ ...here, pull_number, sha: env.SHA, merge_method: env.MERGE_METHOD })
  core.notice(`merge-updates: merged #${pull_number}.`)
}
