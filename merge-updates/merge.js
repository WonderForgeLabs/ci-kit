// Merges the commit that wait.js has checked, and no other.
'use strict'
const { stop } = require('./pull.js')

module.exports = async ({ github, context, core, env = process.env }) => {
  const here = context.repo
  const pull_number = Number(env.PR_NUMBER)
  const { data: pr } = await github.rest.pulls.get({ ...here, pull_number })
  const why = stop(pr, { sha: env.SHA })
  if (why) return core.notice(`merge-updates: #${pull_number} is left alone: ${why}.`)
  if (pr.mergeable_state === 'behind') {
    // The new commit starts this workflow again.
    await github.rest.pulls.updateBranch({ ...here, pull_number, expected_head_sha: env.SHA })
    return core.notice(`merge-updates: brought #${pull_number} up to date. Its checks run again.`)
  }
  await github.rest.pulls.merge({ ...here, pull_number, sha: env.SHA, merge_method: env.MERGE_METHOD })
  core.notice(`merge-updates: merged #${pull_number}.`)
}
