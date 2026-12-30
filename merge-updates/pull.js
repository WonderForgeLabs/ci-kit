// What a pull request must be, whenever this action looks at it.
'use strict'

const HOLD = ['do not merge', 'do-not-merge']

// The reason to leave the pull request alone, or ''.
function stop(pr, { sha = pr.head.sha } = {}) {
  if (pr.state !== 'open') return 'it is closed'
  if (pr.user.login !== 'dependabot[bot]') return 'Dependabot did not open it'
  if (pr.head.repo?.full_name !== pr.base.repo.full_name) return 'its branch is in another repo'
  if (pr.base.ref !== pr.base.repo.default_branch) return 'it does not merge into the default branch'
  if (pr.draft) return 'it is a draft'
  const hold = pr.labels.find((l) => HOLD.includes(l.name.toLowerCase()))
  if (hold) return `the label '${hold.name}' holds it`
  if (pr.head.sha !== sha) return 'it has a newer commit'
  return ''
}

module.exports = { stop }
