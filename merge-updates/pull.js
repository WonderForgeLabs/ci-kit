// What a pull request must be, whenever this action looks at it.
'use strict'

const AUTHOR = 'dependabot[bot]'

// The reason to leave the pull request alone, or ''. `hold` is a label on each line.
function stop(pr, { hold, sha = pr.head.sha }) {
  if (pr.state !== 'open') return 'it is closed'
  if (pr.user.login !== AUTHOR) return 'Dependabot did not open it'
  if (pr.head.repo?.full_name !== pr.base.repo.full_name) return 'its branch is in another repo'
  if (pr.base.ref !== pr.base.repo.default_branch) return 'it does not merge into the default branch'
  if (pr.draft) return 'it is a draft'
  const labels = hold.toLowerCase().split('\n').map((l) => l.trim())
  const held = pr.labels.find((l) => labels.includes(l.name.toLowerCase()))
  if (held) return `the label '${held.name}' holds it`
  if (pr.head.sha !== sha) return 'it has a newer commit'
  return ''
}

module.exports = { AUTHOR, stop }
