#!/usr/bin/env bash
# Takes a label off the pull request. A failure gives only a warning.
#
# Environment: REPO, PR_NUMBER, LABEL (empty: do nothing), GH_TOKEN.
set -uo pipefail

[ -n "${LABEL:-}" ] || exit 0
# Without a name the same call takes off every label, the hold labels too, so an empty
# name must never get that far.
name=$(jq -rn --arg label "$LABEL" '$label | @uri') || name=
# REST: an old gh fails on `gh pr edit` in a repo that had classic projects.
if [ -z "$name" ] || ! gh api -X DELETE "repos/$REPO/issues/$PR_NUMBER/labels/$name" >/dev/null; then
  echo "::warning::Could not take the label $LABEL off #$PR_NUMBER"
fi
