# Design

Why ci-kit is built the way it is. How to use each action is in the
[README](../README.md), and what is left to do is in the
[epic](https://github.com/WonderForgeLabs/ci-kit/issues/2).

## The problem

Eight repos in two orgs each had their own setup for code review, builds, packages and
linting. They had started as copies, and the copies drifted: there were six versions of
the review alone, and a fix had to be made again in each repo. Some repos had no lint
check at all.

## Goals

- A fix lands once and reaches every repo as an update that the repo can check first.
- A repo keeps what is its own: its jobs, its runners, its lint rules and its paths.
- No gate gets weaker by moving to the kit.

Not a goal: one pipeline for all. A repo still writes its own workflows and decides
which jobs it has. The kit holds the steps that the jobs share.

## Decisions

### One public repo

| Option | Why it was or was not chosen |
|---|---|
| **One public repo** (chosen) | One copy serves both orgs, their public repos too. Anyone can read it. |
| A private repo in each org | Two copies to keep alike. Public repos cannot use a private one, so they would still need copies. |
| A full copy in each repo | Every fix needs a pull request with the whole change in each repo. |

What follows from it: code comes into the kit only from repos that are public already.
Anything that is only in a private repo needs its owner's yes first. Secrets, internal
host names and network details never go in.

The kit builds on the reusable actions that were here before, and did not start over.

### Composite actions, not reusable workflows

A composite action runs as steps in the caller's own job. So:

- The job keeps its name, and a branch rule that requires that name keeps working.
- The job runs on any runner that the repo can use. GitHub gives a reusable workflow
  from another org no access to the caller's own runners.
- The workflow file stays in the repo. claude-code-action compares that file with the
  default branch's before it hands out a token.

The price is that each repo has a short workflow file of its own, and passes each secret
as an input.

### Path filters in one file

A repo names its parts once, in `.github/ci-paths.yml`, with patterns to include and to
exclude. Lane selection, the review and linting all read them with the same code, in
[`lib/paths.js`](../lib/paths.js).

- The patterns follow GitHub's own `paths:`, so there is no new syntax to learn. `re:`
  covers what a glob cannot say.
- A filter that cannot be read fails the job. It never means "nothing matches", because
  that would skip work and look green.
- A change to the filters file selects every lane.
- The review reads the file from the base branch, so a pull request cannot take its own
  files out of the review.

### Settings that go straight to the wrapped step

`config` has one property for each step inside a shared job. What is under it reaches
that step under the wrapped action's own option names. The kit adds no names of its own,
so the wrapped action's documentation stays the documentation.

- GitHub takes only text as an input, so `config` is YAML text.
- GitHub cannot fill a whole `with:` from an expression, so each option needs a line of
  its own. [`tools/bind.js`](../tools/bind.js) writes those lines from the wrapped
  action at its pinned commit, and CI fails when they differ.
- A value is bound as an input and is never part of a command, so it cannot inject one.
- An unknown option fails the job. So does one that the kit has to set itself, such as
  the prompt of the review.

### A repo's own lint config wins

Where a repo has a config file for a linter, that file replaces the kit's rules for that
linter. It does not extend them: what you read in the repo is what runs. The kit's rules
count only where the repo has none. The linters' versions are pinned in the kit, so an
update of the kit is the only thing that changes what they find.

### A review and a gate, as two jobs

`claude-review` finds and sorts, and never fails because of a finding.
`claude-review-gate` decides. They are two jobs because claude-code-action changes its
job's token, and a later step that writes with it can be refused.

- **The gate writes a commit status, and that is the required check.** GitHub counts a
  skipped job as a pass. A status that was never written counts as missing.
- **The gate fails closed.** A review that did not finish, has no summary for this
  commit or cannot be read is a failure, with its reason in a comment.
- **Only a finding under `Blocking` stops a merge**, until it is fixed or an open issue
  with the label `pr-feedback` tracks it.
- **A hold label beats everything**, a reason to skip included. The gate reads the labels
  again just before it publishes a pass, so a label that arrives late still counts.
- **The reviewer cannot write code.** Its token can only read the contents, and only the
  kit's settings count, never those in the checkout.
- **The kit reviews itself with the copy on `main`**, so a change to the gate does not
  grade itself.

A merge queue tests a commit of its own, which has no statuses. `carry-status` copies
them there, and writes a failure when it cannot read them.

### A CI gate that selects again

The lanes decide which jobs a change needs. The gate job works the lanes out again and
does not trust the job that it checks. `gate-assert` passes a skipped job only when this
change did not need it. A malformed line or an empty list fails.

### Releases and updates

- `VERSION` is the one source. A merge that changes it makes the tag `vX.Y.Z`, which
  never moves. A repo pins the commit's SHA.
- Dependabot opens the update in each repo. It was chosen because nearly every repo
  already used it for its actions.
- Default rules and review instructions live inside the actions, so the same update
  brings them, and no repo copies a file.
- A new major version means that a repo has to change something.

### Updates of the kit that merge by themselves

An update of the kit may merge with nobody pressing a button, once every check and the
review have passed. A new major version waits for a person. `merge-updates` adds these
limits:

- It merges only a pull request of Dependabot in which every changed line is a pin of
  the kit, and only to the commit of the release that the line names.
- It counts only a review that was started for that update, and not a pass that a gate
  gives Dependabot without one.
- It respects hold labels and drafts, and never starts a failed review again.
- It merges the commit that it has checked and no other.
- `GITHUB_TOKEN` may not merge a change of a workflow file, so the merge needs a GitHub
  App. The app's token is made only after everything has passed.

It runs on a schedule, because a run that Dependabot's pull request starts gets none of
the repo's Actions secrets.

## How the parts fit

```mermaid
flowchart TD
  paths[".github/ci-paths.yml"] --> lanes["select-lanes"]
  lanes --> jobs["The repo's own jobs: lint, image, npm-publish, nuget-publish and others"]
  jobs --> ci["gate-assert: the required CI check"]
  paths -->|"read from the base branch"| review["claude-review"]
  review --> gate["claude-review-gate: the required commit status"]
  followup["follow-up-issues"] -->|"tracks what stays open"| gate
  ci --> merge["Merge"]
  gate --> merge
  gate -->|"merge queue"| carry["carry-status"] --> merge
```

```mermaid
flowchart LR
  version["VERSION changes on main"] --> tag["Release vX.Y.Z"]
  tag --> bot["Dependabot opens an update in each repo"]
  bot --> checks["The repo's checks and review"]
  checks -->|"minor or patch"| auto["merge-updates"]
  checks -->|"major"| person["A person merges"]
```

## How a repo moves

1. A first pull request adds only `claude-review.yml`. The repo's old review reviews it.
   It holds nothing else, because the new workflow has to be on the default branch
   before it can review a pull request.
2. A second one removes the old review and moves the bot, linting and packages. It edits
   the review workflow again, so start its review by hand from the default branch.
3. Point the branch rule at the gate's commit status. Where the rule already asks for a
   name, keep it with `status-context`.
4. Give the kit a Dependabot group of its own.

The repo keeps its own lint config and path filters.

## Open decisions

- **Which GitHub App `merge-updates` signs in with.** The owner has approved that updates
  merge by themselves, but not yet an app for it. Until then no repo turns it on, and a
  person merges the updates.
