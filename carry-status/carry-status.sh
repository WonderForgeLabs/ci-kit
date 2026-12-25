#!/usr/bin/env bash
# Publishes the statuses in CONTEXTS on QUEUE_SHA, as they are on the head of the pull
# request that QUEUE_REF names. Exits 1 unless each one is a success.
#
# The queue tests a group of pull requests one entry at a time, and each entry's ref
# names the pull request that it adds. The ones before it must pass in their own entry,
# which the queue asks for only with "Only merge non-failing pull requests" on
# (ALLGREEN). With it off, a later entry merges an earlier one that failed, so then
# every status is a failure.
#
# Whatever cannot be read becomes a failure on the queue's commit, never a missing
# status: the queue would wait for that until it times out.
set -euo pipefail
: "${REPO:?}" "${QUEUE_SHA:?runs only on merge_group}" "${BASE_REF:?}"

pr='' head='' why=''
if [[ "${QUEUE_REF:-}" =~ /pr-([0-9]+)-[0-9a-f]+$ ]]; then
  pr="${BASH_REMATCH[1]}"
  head=$(gh api "repos/$REPO/pulls/$pr" --jq .head.sha) || head=''
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || why="Could not read the head of #$pr."
else
  why="Could not read a pull request's number from the queue's branch."
fi
if [ -z "$why" ]; then
  base="${BASE_REF#refs/heads/}"
  if ! strategies=$(gh api --paginate "repos/$REPO/rules/branches/$(jq -rn --arg b "$base" '$b | @uri')" --jq '.[] | select(.type == "merge_queue") | .parameters.grouping_strategy'); then
    why="Could not read the queue's settings."
  elif [ -z "$strategies" ]; then
    # Such as a queue from a classic branch protection rule, which only an admin can read.
    echo "::warning::No ruleset sets this queue, so its settings cannot be checked. \"Only merge non-failing pull requests\" must be on."
  elif grep -qvx ALLGREEN <<<"$strategies"; then
    why='Turn on "Only merge non-failing pull requests" in the queue.'
  fi
fi
# The newest status of each context comes first.
statuses=''
if [ -z "$why" ] && ! statuses=$(gh api --paginate "repos/$REPO/commits/$head/statuses?per_page=100"); then
  why="Could not read the statuses of #$pr."
fi

failed=0 count=0
while read -r context; do
  [ -n "$context" ] || continue
  count=$((count + 1))
  state=failure text="$why"
  if [ -z "$why" ]; then
    found=$(jq -rs --arg c "$context" 'add // [] | map(select(.context == $c)) | first | .state // "missing"' <<<"$statuses") || found=unreadable
    text="#$pr at ${head:0:12} has $context=$found."
    [ "$found" != success ] || state=success
  fi
  echo "$context=$state: $text"
  gh api -X POST "repos/$REPO/statuses/$QUEUE_SHA" -f state="$state" -f context="$context" \
    -f description="${text:0:140}" -f target_url="${RUN_URL:-}" >/dev/null \
    || { echo "::error::Could not publish $context. Check that the job has 'statuses: write'."; failed=1; }
  [ "$state" = success ] || failed=1
done <<<"${CONTEXTS:-}"
[ "$count" -gt 0 ] || { echo "::error::contexts names no status"; exit 1; }
exit "$failed"
