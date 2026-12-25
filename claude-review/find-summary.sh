#!/usr/bin/env bash
# Prints the id of the review summary posted for $HEAD_SHA on $REPO's pull
# request $PR_NUMBER. Exit 0 found, 1 none, 3 when the comments cannot be read.
# Needs GH_TOKEN.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
comments=$(mktemp)
trap 'rm -f "$comments"' EXIT
if ! gh api --paginate "repos/$REPO/issues/$PR_NUMBER/comments?per_page=100" | jq -s 'add // []' > "$comments"; then
  echo "::warning::Could not read the comments of $REPO#$PR_NUMBER." >&2
  exit 3
fi
status=0
"$here/../review-summary-for-sha/review-summary-for-sha.sh" "$HEAD_SHA" "$comments" || status=$?
[ "$status" -le 1 ] || exit 3
exit "$status"
