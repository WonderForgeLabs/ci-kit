# ci-kit

Shared CI building blocks for the repos in WonderForgeLabs and eh-homelab.

The kit started from eh-homelab/ScadBuddy's CI. That CI runs only the jobs a
change needs, and its gate fails when a needed job did not run. Before the kit,
each repo kept its own copy of these scripts, and the copies drifted.

## Why this repo is public

Both orgs are on the GitHub Team plan. On that plan, a private repo can share
actions only with repos in its own org. A public repo can share with every
org, and with public repos too. So the kit is public. Do not put secrets,
internal host names or network details in it.

## Actions

Each action is a composite action. It runs as steps in your own job, so your
job names, and the required check names that rulesets pin, do not change.

| Action | What it does |
|---|---|
| `changed-paths` | Writes the paths a `pull_request` or `merge_group` change touches to a file. |
| `select-lanes` | Decides which lanes a change needs, from a lanes config file in your repo. |
| `gate-assert` | Fails the gate job unless every job the change needs succeeded. |
| `claude-review` | Reviews a pull request with Claude and classifies the findings. |
| `claude-review-gate` | Passes or fails the pull request on those findings, as a commit status. |
| `review-summary-for-sha` | Finds the `claude[bot]` review summary stamped for one commit. |

Each script has a `*.test.sh` file beside it. The tests run in this repo's CI.

## Lanes config

Put the lane rules in `.github/ci-lanes.conf`. A lane is true when a changed
path that is not docs matches its regular expression (ERE).

```text
# Fragments that later rules use as ${name}.
def wiring = ^\.github/workflows/ci\.yml$|^\.github/ci-lanes\.conf$

lane dotnet = ^(src/.+\.(cs|csproj)$|tests/|Directory\.(Build|Packages)\.props$)|${wiring}
lane web    = ^(src/web/|src/lenses/)|${wiring}
# A lane can include another lane.
lane e2e    = (${dotnet})|(${web})

docs = ^(docs/.+\.md|(.+/)?(CLAUDE|AGENTS)\.md)$
keep = (^|/)vendor/
```

- `def`: a named fragment. It is not printed.
- `lane`: printed as `<name>=true|false`, in file order.
- `docs`: paths that select no lane. When every changed path is docs,
  `docs_only` is true.
- `keep`: paths that are never docs, even when `docs` matches.

A config error stops the run with exit 2. It never reads as "no lanes".

## Example

```yaml
on:
  pull_request:
  merge_group:
  push:
    branches: [main]

jobs:
  lanes:
    runs-on: ubuntu-latest
    outputs:
      lanes: ${{ steps.lanes.outputs.lanes }}
    steps:
      - uses: actions/checkout@<sha> # v7
        with:
          fetch-depth: 2 # changed-paths needs the merge commit's parents
      - id: lanes
        uses: WonderForgeLabs/ci-kit/select-lanes@<sha> # v1.0.0

  web:
    needs: lanes
    if: fromJSON(needs.lanes.outputs.lanes).web
    runs-on: ubuntu-latest
    steps:
      - run: echo build and test the web app

  gate:
    name: CI Gate # the required check
    needs: [lanes, web]
    if: ${{ !cancelled() }} # never let an upstream failure skip the gate
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<sha> # v7
        with:
          fetch-depth: 2
      # Select the lanes again. Do not trust the job that the gate checks.
      - id: lanes
        uses: WonderForgeLabs/ci-kit/select-lanes@<sha> # v1.0.0
      - uses: WonderForgeLabs/ci-kit/gate-assert@<sha> # v1.0.0
        with:
          checks: |
            true ${{ needs.lanes.result }} Select lanes
            ${{ fromJSON(steps.lanes.outputs.lanes).web }} ${{ needs.web.result }} Web
```

A push, a schedule, a dispatch, or a diff that cannot be read selects every
lane.

## Code review

`claude-review` reviews the change and posts one comment with three sections.
Only findings under `Blocking` stop the merge. `claude-review-gate` then passes
the pull request when each of those is fixed, or is tracked in an open issue with
the label `pr-feedback`. This repo's own
[`claude-review.yml`](.github/workflows/claude-review.yml) is a full example. In
your repo, replace its two local `uses:` lines with
`WonderForgeLabs/ci-kit/claude-review@<sha>` and
`WonderForgeLabs/ci-kit/claude-review-gate@<sha>`, and drop the `.kit` checkout.

- **Say what your repo is** in `about`, and what to look for in `focus`. The rest
  of the review's instructions come with the kit.
- **Require the commit status** (`status-context`, by default `claude-review`) in
  your branch rule, not the job. GitHub counts a skipped job as a pass.
- **Grade again without a new review**: run the workflow by hand with `gate_only`,
  for example after the open findings were filed as issues.
- **Skip on purpose**, for example for Dependabot, with `skip-reason` on the gate.
- **A pull request that edits the review workflow** is not reviewed by itself:
  claude-code-action refuses to run a workflow that differs from the default
  branch's. The gate fails and asks you to run the workflow by hand from the
  default branch, which does review it.
- **A pull request from a fork** is refused unless you set `allow-forks`, because a
  run by hand has your secrets.
- **With a merge queue**, publish the status for the queue's commit too, from the
  pull request's own status. Do not use `skip-reason` there: it checks nothing.

The review needs the secret `CLAUDE_CODE_OAUTH_TOKEN`, and the
[Claude GitHub App](https://github.com/apps/claude) on the repo.

## Versions

- `VERSION` holds the version. A merge to `main` that changes it creates the
  tag `vX.Y.Z` and moves `vX` to the same commit.
- A released tag never changes. To change behavior, release a new version.
- Pin a commit SHA, with the version in a comment.
- Dependabot opens the update in each repo that uses the kit. It needs a
  `github-actions` entry in that repo's `.github/dependabot.yml`. Dependabot
  updates the SHA and the version comment together.
- Config files that belong to an action, such as default rules, live inside the
  action. A version bump brings them too, so no repo copies them.

## Using the kit from another org

- Your org's Actions policy must allow `WonderForgeLabs/ci-kit`. Check this
  when the org allows only selected actions.
- An action cannot read secrets by itself. Pass each one as an input.
