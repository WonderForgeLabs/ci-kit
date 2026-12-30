// Decides from GitHub's own records whether every check of a commit is done.
'use strict'

const PASSED = ['success', 'skipped', 'neutral']

// The newest run of each workflow and event counts: a run that was replaced does not.
// A skipped run replaces nothing, for example the one that a new label started.
function newest(runs) {
  const last = new Map()
  const skipped = (run) => run.conclusion === 'skipped'
  for (const run of runs) {
    const key = `${run.workflow_id} ${run.event}`
    const other = last.get(key)
    if (!other || skipped(other) || (!skipped(run) && run.run_number > other.run_number)) last.set(key, run)
  }
  return [...last.values()]
}

// The newest status of each context. `statuses` is newest first, as GitHub lists them.
function latest(statuses) {
  const last = new Map()
  for (const s of statuses) if (!last.has(s.context)) last.set(s.context, s)
  return [...last.values()]
}

// { runs, checks, statuses } of one commit. `review` is the newest status that a started
// review wrote, or undefined: a repo can let its gate pass Dependabot without a review,
// and that pass is in `statuses` under the same `context`, so it is not read from there.
// `seen` is the id of the status of a cancelled review that was started again.
// Returns { state: 'passed' | 'waiting' | 'failed', why }.
function ready({ runs, checks, statuses, context, review, seen, ignore }) {
  const waiting = []
  for (const run of newest(runs.filter((r) => !ignore.includes(r.path)))) {
    if (run.status !== 'completed') waiting.push(run.name)
    else if (!PASSED.includes(run.conclusion)) return { state: 'failed', why: `${run.name}: ${run.conclusion}` }
  }
  // The checks that are jobs are in the runs above.
  for (const check of checks.filter((c) => !/\/actions\/runs\/\d+\/job\//.test(c.details_url || ''))) {
    if (check.status !== 'completed') waiting.push(check.name)
    else if (!PASSED.includes(check.conclusion)) return { state: 'failed', why: `${check.name}: ${check.conclusion}` }
  }
  for (const s of latest(statuses).filter((s) => s.context !== context)) {
    if (s.state === 'pending') waiting.push(s.context)
    else if (s.state !== 'success') return { state: 'failed', why: `${s.context}: ${s.state}` }
  }
  if (!review || review.state === 'pending' || review.id === seen) waiting.push(context)
  else if (review.state !== 'success') return { state: 'failed', why: `${context}: ${review.state}` }
  return waiting.length ? { state: 'waiting', why: waiting.join(', ') } : { state: 'passed', why: '' }
}

module.exports = { ready }
