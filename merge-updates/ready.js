// Decides from GitHub's own records whether every check of a commit is done.
'use strict'

const PASSED = ['success', 'skipped', 'neutral']

// The newest run of each workflow and event counts: a run that was replaced does not.
function newest(runs) {
  const last = new Map()
  for (const run of runs) {
    const key = `${run.workflow_id} ${run.event}`
    const other = last.get(key)
    if (!other || run.run_number > other.run_number) last.set(key, run)
  }
  return [...last.values()]
}

// { runs, checks, statuses } of one commit. `review` is the context of the review's
// status, and `seen` the id of the one that was there before this review started.
// Returns { state: 'passed' | 'waiting' | 'failed', why }.
function ready({ runs, checks, statuses, review, seen, ignore }) {
  const waiting = []
  for (const run of newest(runs.filter((r) => !ignore.includes(r.path)))) {
    if (run.status !== 'completed') waiting.push(run.name)
    else if (!PASSED.includes(run.conclusion)) return { state: 'failed', why: `${run.name}: ${run.conclusion}` }
  }
  // Checks of GitHub Actions are in the runs above.
  for (const check of checks.filter((c) => c.app?.slug !== 'github-actions')) {
    if (check.status !== 'completed') waiting.push(check.name)
    else if (!PASSED.includes(check.conclusion)) return { state: 'failed', why: `${check.name}: ${check.conclusion}` }
  }
  let reviewed = false
  for (const { context, state, id } of statuses) {
    if (context === review) {
      if (id === seen && state !== 'success') continue
      if (state === 'success') reviewed = true
      else if (state !== 'pending') return { state: 'failed', why: `${context}: ${state}` }
    } else if (state === 'pending') waiting.push(context)
    else if (state !== 'success') return { state: 'failed', why: `${context}: ${state}` }
  }
  if (!reviewed) waiting.push(review)
  return waiting.length ? { state: 'waiting', why: waiting.join(', ') } : { state: 'passed', why: '' }
}

module.exports = { ready }
