#!/usr/bin/env bash
# Opens or refreshes the pull request with the changes that update-linters.js made in
# the checkout. CHANGES holds what that script printed: one line for each linter.
set -euo pipefail

branch=deps/linters
: "${CHANGES:?}"
title="deps: Update $(paste -sd , <<<"$CHANGES" | sed 's/,/, /g')"

# A person who closed this update without a merge does not want it. A newer release of a
# linter has another title. A fork can have a branch of this name too, and does not count.
closed=$(gh pr list --head "$branch" --state closed --limit 100 --json title,mergedAt,isCrossRepository \
  --jq '.[] | select(.mergedAt == null and .isCrossRepository == false) | .title')
if grep -qxF "$title" <<<"$closed"; then
  echo "::warning::\"$title\" was closed without a merge, so this does not open it again."
  exit 0
fi

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git switch -qC "$branch"
git commit -qam "$title"

# Empty when there is no such branch. An error ends this.
theirs=$(git ls-remote origin "refs/heads/$branch" | cut -f 1)
if [ -n "$theirs" ]; then
  git fetch -q --depth 1 origin "$theirs"
  if [ "$(git log -1 --format=%ae "$theirs")" != "$(git config user.email)" ]; then
    echo "::warning::Somebody added a commit to $branch, so this leaves it as it is."
    exit 0
  fi
fi
# A push of the same files would only ask for a new approval of the checks.
if [ -z "$theirs" ] || ! git diff --quiet "$theirs" HEAD; then
  git push -q --force-with-lease="$branch:$theirs" origin "$branch"
fi

body=$(mktemp)
trap 'rm -f "$body"' EXIT
{
  printf '%s\n\n' "$CHANGES"
  echo "The SHA-256 values are of the files that GitHub serves now. A merge releases the version in \`VERSION\`."
  if grep -q '^actionlint ' <<<"$CHANGES"; then
    printf '\n%s\n' \
      "If this actionlint knows the inputs of \`actions/create-github-app-token@v3\`, take the two \`-ignore\` lines out of \`lint/run-linter.sh\`."
  fi
  printf '\n%s\n' 'To start the checks, press "Approve workflows to run".'
} >"$body"
number=$(gh pr list --head "$branch" --state open --json number,isCrossRepository \
  --jq 'map(select(.isCrossRepository == false)) | .[0].number // empty')
if [ -n "$number" ]; then
  gh pr edit "$number" --title "$title" --body-file "$body"
else
  gh pr create --head "$branch" --title "$title" --body-file "$body"
fi
