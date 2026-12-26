#!/usr/bin/env bash
# Prints the hold label that is on the pull request.
# Exit 0: there is one. 1: there is none. 2: the labels could not be read.
#
# Environment: HOLD_LABELS (one a line, empty for no holds), REPO, PR_NUMBER, GH_TOKEN.
set -uo pipefail

holds=$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//; /^$/d' <<<"${HOLD_LABELS:-}")
[ -n "$holds" ] || exit 1
[ -n "${REPO:-}" ] && [ -n "${PR_NUMBER:-}" ] || { echo '::error::hold.sh: REPO and PR_NUMBER are needed to read the labels' >&2; exit 2; }
labels=$(gh api "repos/$REPO/pulls/$PR_NUMBER" --jq '.labels[].name') || exit 2
# grep's own exit codes are the same three.
grep -m 1 -ixFf <(printf '%s\n' "$holds") <<<"$labels"
