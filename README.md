# ci-kit

Shared CI building blocks for the repos in WonderForgeLabs and eh-homelab.

The kit started from eh-homelab/ScadBuddy's CI. That CI runs only the jobs a
change needs, and its gate fails when a needed job did not run. Before the kit,
each repo kept its own copy of these scripts, and the copies drifted.

Why the kit is built this way is in [docs/design.md](docs/design.md).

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
| `select-lanes` | Decides which lanes a change needs, from the path filters in your repo. |
| `gate-assert` | Fails the gate job unless every job the change needs succeeded. |
| `claude-review` | Reviews a pull request with Claude and classifies the findings. |
| `claude-review-gate` | Passes or fails the pull request on those findings, as a commit status. |
| `claude-bot` | Answers an `@claude` comment, review or issue. |
| `follow-up-issues` | Files a pull request's open review findings as issues. |
| `lint` | Runs actionlint, shellcheck, yamllint, markdownlint and hadolint. |
| `image` | Builds a container image and pushes it with its tags. |
| `npm-publish` | Builds an npm package and publishes it. |
| `nuget-publish` | Packs .NET projects and publishes the packages. |
| `merge-updates` | Merges Dependabot's update of the kit once every check and the review have passed. |
| `carry-status` | In a merge queue, publishes a pull request's statuses on the queue's commit. |
| `review-summary-for-sha` | Finds the `claude[bot]` review summary stamped for one commit. |

Each script has a test file beside it. The tests run in this repo's CI.

## Path filters

Name the parts of your repo once, in `.github/ci-paths.yml`:

```yaml
web: ['src/web/**', 're:^package(-lock)?\.json$']
api: ['src/api/**', '!src/api/generated/**']
docs: ['docs/**', '**/CLAUDE.md', '!**/vendor/**']
```

- A pattern is a glob with the rules of GitHub's own `paths:`. `re:` in front makes
  it a JavaScript regular expression. `!` in front excludes.
- The last pattern that matches a path decides. A list with only `!` patterns starts
  from every path.
- Patterns start at the root of the repo, with no `/` or `./` in front.
- Quote a pattern that starts with `*` or `!`, or that has a comma or bracket.
- A filter can include another one through a YAML anchor. A name that starts with `_`
  is only a part for others, not a lane:

  ```yaml
  _wiring: &wiring [Dockerfile, .github/workflows/ci.yml]
  api: &api [*wiring, 'src/api/**']
  e2e: [*api, 'e2e/**']
  ```

A mistake in the file fails the job. It never reads as "nothing matches".

`select-lanes` turns each filter into a lane, true when the change touches it. The
name `docs` is special: a path in it selects no other lane, and `docs_only` is true
when every changed path is in it. A change to the filters file selects every lane.

## Settings of a shared job

A job that wraps other actions takes the same two inputs:

```yaml
- uses: WonderForgeLabs/ci-kit/claude-review@<sha> # v2.0.0
  with:
    claude-code-oauth-token: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
    paths: web
    config: |
      review:
        claude_args: --max-turns 60
        show_full_output: true
```

- `paths` limits the job to some files. Give the name of a filter, or patterns, one a
  line.
- `config` has one property for each step inside the job. What you put under it goes
  to that step unchanged, by the wrapped action's own option names.

An option that the step does not have fails the job, and so does one that the kit has
to set itself; the message says what to use instead. `config` is not a place for a
secret that GitHub does not know: pass `${{ secrets.NAME }}`, which the log masks.

## Which runner

GitHub's runners are fast, but in a private repo each minute past the plan's included
usage costs money. Your own small runners are free, but slow for a build. So choose by run time:

| Job | Runs on |
|---|---|
| Any job in a public repo | GitHub's standard runners. They are free there, and a pull request from a fork must not run on your own machines. |
| Private repo, more than 5 minutes on average | GitHub's runners. |
| Private repo, 5 minutes or less on average | Your own light runners. GitHub bills each job as whole minutes, so a job of 5 seconds costs a full one. |
| A job that needs a private network | Your own runners, however long it takes. |

- **Measure where the job runs now**, over its recent successful runs, from its start to its
  end. Leave out the time it waited for a runner. A build that takes 28 minutes on a
  busy machine of your own can take 5 on GitHub's.
- **Try the standard runner first.** The larger ones cost more, also in a public repo.
- **A job that frees your own runners**, such as one that cancels the runs of a closed pull
  request, belongs on GitHub's, because it must not wait for the machines that it frees.
- The examples here say `ubuntu-latest`. In a private repo, put the label of your light
  runners there for `lanes`, the gates and `carry-status`: they take seconds.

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
        uses: WonderForgeLabs/ci-kit/select-lanes@<sha> # v2.0.0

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
        uses: WonderForgeLabs/ci-kit/select-lanes@<sha> # v2.0.0
      - uses: WonderForgeLabs/ci-kit/gate-assert@<sha> # v2.0.0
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
- **Limit it** with `paths`. The filters file is read from the base branch, so a pull
  request cannot take its own files out of the review. So add the file before you
  name a filter from it. Changes under `.github` and to any `action.yml` are always reviewed,
  because they can set `paths`. It needs a checkout with `fetch-depth: 0`. When none of the changed files
  is in scope, the gate passes and says so.
- **Set the review's own options** with `config`, under `review`, and those of the
  step that sorts the findings under `classify`. In `claude_args`, `--model` replaces
  the kit's model and `--allowedTools` adds to the kit's tools. Runs that a bot starts,
  such as Dependabot's, are reviewed; set `allowed_bots` to change that.
- **Require the commit status** (`status-context`, by default `claude-review`) in
  your branch rule, not the job. GitHub counts a skipped job as a pass.
- **Grade again without a new review**: run the workflow by hand with `gate_only`,
  for example after the open findings were filed as issues.
- **Hold a pull request** with a label: name it in `hold-labels`, and the gate fails
  while it is there, whatever the review found. For the label to count at once, run the
  workflow on `labeled` and `unlabeled` for it, as the example does.
- **Skip on purpose**, for example for Dependabot, with `skip-reason` on the gate.
- **A pull request that edits the review workflow** is not reviewed by itself:
  claude-code-action refuses to run a workflow that differs from the default
  branch's. The gate fails and asks you to run the workflow by hand from the
  default branch, which does review it.
- **A pull request from a fork** is refused unless you set `allow-forks`, because a
  run by hand has your secrets.
- **With a merge queue**, publish the status for the queue's commit too, as below. Keep
  "Only merge non-failing pull requests" on in the queue, or it fails. It copies the
  status once, so take a pull request out of the queue to hold it. Do not use
  `skip-reason` there: it checks nothing.

```yaml
on:
  merge_group:
jobs:
  review-status:
    runs-on: ubuntu-latest
    permissions:
      pull-requests: read
      statuses: write
    steps:
      - uses: WonderForgeLabs/ci-kit/carry-status@<sha> # v2.4.0
```

The review needs the secret `CLAUDE_CODE_OAUTH_TOKEN`, and the
[Claude GitHub App](https://github.com/apps/claude) on the repo.

## The @claude bot

```yaml
on:
  issue_comment:
    types: [created]
  pull_request_review_comment:
    types: [created]
  pull_request_review:
    types: [submitted]
  issues:
    types: [opened, assigned]
jobs:
  claude:
    if: >-
      contains(github.event.comment.body || github.event.review.body, '@claude') ||
      (github.event_name == 'issues' &&
      (contains(github.event.issue.body, '@claude') || contains(github.event.issue.title, '@claude')))
    runs-on: ubuntu-latest
    permissions:
      contents: write
      pull-requests: write
      issues: write
      id-token: write
      actions: read
    steps:
      - uses: actions/checkout@<sha> # v7
      - uses: WonderForgeLabs/ci-kit/claude-bot@<sha> # v2.5.0
        with:
          claude-code-oauth-token: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
          app-id: ${{ secrets.MY_APP_ID }} # optional
          app-private-key: ${{ secrets.MY_APP_PRIVATE_KEY }}
          instructions: |
            Run `go vet ./...` and `go test ./...` before you say that a change is done.
          config: |
            claude:
              claude_args: --model opus --allowedTools "Bash(go:*)"
```

- **Only people with write access** get an answer. For anybody else the run is green and
  does nothing. Bots need a name in `allowed_bots`. `allowed_non_write_users` works only
  with an app of your own.
- **Tools that the bot needs**, such as an SDK, go in a step before it.
- **A GitHub App of your own** lets the bot change workflow files, which the Claude app
  cannot. Without one, leave out both inputs.
- **A usage limit** is named in the run's error, such as `Claude did not complete: You've hit
  your 5-hour limit`. Whatever rotates your login can find the run by it.
- **`instructions`** go to Claude as they are, except that a heading becomes bold and a
  `\` goes in front of a `#` that starts any other line.
  Anything that a person working on the repo must know too belongs in its CLAUDE.md.

## Follow-up issues

`follow-up-issues` reads the review comments of a pull request, groups the findings that
are still open, and files an issue for each group with the label `pr-feedback`. The merge
gate counts those findings as settled. The job fails when no such issue is there after it,
and puts the label `failed:pr-follow-up-issues` on the pull request. A pull request from a
fork gets no secrets, so it does not work there.

```yaml
on:
  pull_request:
    types: [labeled]
concurrency: # `labeled` runs for every label, so another one must not end a run
  group: follow-up-${{ github.event.pull_request.number }}-${{ github.event.label.name }}
jobs:
  follow-up:
    if: github.event.label.name == 'claude-make-follow-up-issues'
    runs-on: ubuntu-latest
    timeout-minutes: 20
    permissions:
      contents: read
      pull-requests: write
      issues: write
      id-token: write
    steps:
      - uses: actions/checkout@<sha> # v7
        with:
          ref: ${{ github.event.pull_request.head.sha }}
      - uses: WonderForgeLabs/ci-kit/follow-up-issues@<sha> # v2.5.0
        with:
          claude-code-oauth-token: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
```

## Kit updates that merge by themselves

`merge-updates` starts the review of Dependabot's update of the kit, waits for it and
for every other check, and merges the pull request. It leaves a pull request alone when:

- a changed line is not a pin of the kit, or the pins move to different versions
- the update is a new major version, which a person merges
- one of the `hold-labels` is on it (`do not merge` and `do-not-merge` if you set none),
  or it is a draft

A red check or a review with blocking findings fails the job, and the pull request stays
open. So does a SHA that is not the commit of the release that its comment names. A review
that failed is not started again: read it, start the review workflow by hand if the
failure was a fault, and the next run merges the update when that review passes.

It counts only a review that was started for the update with `workflow_dispatch`, as it
does itself. A pass that the gate gives Dependabot with `skip-reason` is not one.

```yaml
name: Merge kit updates
on:
  schedule:
    # Dependabot looks on Mondays. The next two days catch what was not ready.
    - cron: '41 9 * * 1-3'
  workflow_dispatch:
permissions: {}
concurrency:
  group: merge-kit-updates
jobs:
  merge:
    runs-on: ubuntu-latest
    timeout-minutes: 100
    permissions:
      actions: write # to start the review
      checks: read
      contents: read
      pull-requests: read
      statuses: read
    steps:
      - uses: WonderForgeLabs/ci-kit/merge-updates@<sha> # vX.Y.Z
        with:
          app-client-id: ${{ secrets.APP_CLIENT_ID }} # or the app's id
          app-private-key: ${{ secrets.APP_PRIVATE_KEY }}
```

GitHub does not let `GITHUB_TOKEN` merge a change of a workflow file, so the merge needs a
GitHub App that may write contents, pull requests and workflows. Its token is made only
after everything has passed. The job runs on a schedule because a run that Dependabot's
own pull request starts gets none of the repo's Actions secrets.

Where a branch must be up to date before a merge, the app updates it, and a later run
merges it. Dependabot leaves that pull request as it is from then on. In a repo whose rules
ask for a person's approval, the job fails until somebody has approved.

Give the kit a Dependabot group of its own, or its update arrives together with others
and waits for a person:

```yaml
    groups:
      ci-kit:
        patterns: ['WonderForgeLabs/ci-kit*']
```

## Linting

```yaml
- uses: actions/checkout@<sha> # v7
- uses: WonderForgeLabs/ci-kit/lint@<sha> # v2.2.0
  with:
    linters: actionlint shellcheck yamllint # default: these, markdownlint and hadolint
    paths: |
      !**/vendor/**
    config: |
      shellcheck:
        args: --severity=warning
```

- **Your repo's own config file wins.** When the root has a `.yamllint`,
  `.markdownlint.jsonc`, `.markdownlint-cli2.jsonc`, `.shellcheckrc`, `.hadolint.yaml`
  or `.github/actionlint.yaml`, that linter reads it and none of the kit's rules. The
  other names that a linter knows, such as `.yamllint.yml`, count too.
  Without one, the kit's rules in [`lint/defaults`](lint/defaults) count for yamllint
  and markdownlint, and the linter's own defaults for the others. shellcheck always
  gets `-x`, so it reads a file that a script sources, also one outside `paths`, and
  doesn't report SC1091 for it. A `globs` in your
  `.markdownlint-cli2.jsonc` also replaces the files that markdownlint gets.
- It lints the files that git tracks. A linter with no file to lint is skipped.
- Every linter runs, also after one has failed. The last step names those that failed.
- The kit pins each linter's version, so an update of the kit is what changes the rules.
- `config` takes `args`, the linter's own flags, for each linter but markdownlint. That
  one has its config file.
- The runner needs Linux and, for yamllint, `python3` with `pip`.

## Images and packages

```yaml
permissions:
  contents: read
  packages: write
steps:
  - uses: actions/checkout@<sha> # v7
  - uses: WonderForgeLabs/ci-kit/image@<sha> # v2.3.0
    with:
      image: forge-api # ghcr.io/<owner>/forge-api
      push: ${{ github.event_name != 'pull_request' }}
      config: |
        build:
          file: src/api/Dockerfile
          cache-from: type=gha
          cache-to: type=gha,mode=max
```

- **`image`** tags with `sha-<short sha>`, with the version on a `v*` tag, and with
  `latest` on a push to the default branch. `tags` under `metadata`
  replaces all three. The other steps are `login`, `buildx` and `build`, each with the
  options of its Docker action. The build context is the checkout.
- **`npm-publish`** takes a `directory`. **`nuget-publish`** takes `projects`, one a line.
  Both take the version from a tag such as `v1.2.3`, or else from the package itself,
  publish to GitHub Packages, and leave a version alone that is already there. An npm
  prerelease gets the tag `next`, unless `args` names another. With no
  `package-lock.json`, `npm-publish` installs nothing: do that in a step before it. The
  job's own token goes to GitHub Packages only; give a `token` for another registry.
- To build only what a change touches, put `select-lanes` in front.

## Wrapped actions

`node tools/bind.js` reads the options of each action that the kit wraps, at its
pinned commit, and writes them into the kit's action. CI fails when they differ, so
after an update of a wrapped action, run it on that pull request.

Dependabot updates the wrapped actions and `lint/requirements.txt`. The linters in
`lint/tools.txt` it cannot read, so `linter-updates.yml` looks for their releases each
week and opens a pull request with the new SHA-256 values and the next `VERSION`. Close it
to skip those releases. A change of `lint/tools.txt` by hand needs a new `VERSION` too.

## Versions

- `VERSION` holds the version. A merge to `main` that changes it creates the
  tag `vX.Y.Z` and moves `vX` to the same commit.
- A released tag never changes. To change behavior, release a new version.
- A new major version when a repo has to change something to update. A mistake in a
  file that the kit used to ignore, and now refuses, is a fix and not a new major
  version: 2.2.0 refuses a pattern that ends in `/`, which never matched, and a `docs`
  filter with only `!` patterns, which hid every other change.
- A newer linter is a new minor version, also when it finds more: a repo sees that in
  the lint job of its update pull request, and can turn a rule off in its own config or
  `args`. Only a new major version of the linter itself makes one of the kit.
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
