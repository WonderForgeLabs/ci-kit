#!/usr/bin/env bash
# Fails unless the findings of PR_NUMBER are tracked: this run's summary comment, the
# one of the Claude app that holds MARKER, links an open issue with ISSUE_LABEL that
# was filed for this pull request. An issue of an earlier run counts, because a second
# run can rightly find everything filed. A run with nothing to track fails too: somebody
# asked for the findings to be filed, so "there are none" is for a person to read.
#
# A failure puts FAILED_LABEL on the pull request, and a success takes it off, so that
# the ones to run again can be listed. Claude itself can finish well and file nothing.
set -uo pipefail
: "${REPO:?}" "${PR_NUMBER:?}" "${MARKER:?}" "${ISSUE_LABEL:?}" "${FAILED_LABEL:?}"

fail() {
  echo "::error::$1"
  gh label create "$FAILED_LABEL" --repo "$REPO" --color b60205 \
    --description "Its review findings were not filed as issues. Run it again" >/dev/null 2>&1 || true
  gh api "repos/$REPO/issues/$PR_NUMBER/labels" -f "labels[]=$FAILED_LABEL" >/dev/null \
    || echo "::warning::Could not put the label $FAILED_LABEL on #$PR_NUMBER"
  exit 1
}

[ "${PROMPT_OUTCOME:-success}" = success ] || fail "Claude did not start: the config could not be read or the prompt could not be written. The first red step says why."
[ "${STEP_OUTCOME:-success}" = success ] || fail "Claude did not finish, so some findings may not be filed."
# Listed, not searched: the search index lags behind an issue that is just created.
comments=$(gh api --paginate "repos/$REPO/issues/$PR_NUMBER/comments?per_page=100") || fail "Could not read the comments of #$PR_NUMBER."
issues=$(gh api --paginate -X GET "repos/$REPO/issues" -f labels="$ISSUE_LABEL" -f state=open -F per_page=100) || fail "Could not list the $ISSUE_LABEL issues."

summary=$(jq -r --arg m "$MARKER" '.[] | select(.user.login == "claude[bot]" and (.body // "" | contains($m))) | .body' <<<"$comments")
[ -n "$summary" ] || fail "Claude posted no summary on #$PR_NUMBER. Count its findings as not filed."

# "#12", "owner/repo#12" or an issue's URL, each with what stands before it, so that
# another repo's #12 is not taken for this one's. A pull request has labels too, so
# those are left out.
linked=$(grep -oE '[[:alnum:]_./-]*(#|/issues/)[0-9]+' <<<"$summary" \
  | grep -iE "^((${REPO//./\\.})?#|//github\.com/${REPO//./\\.}/issues/)[0-9]+\$" | grep -oE '[0-9]+$' | sort -u)
open=$(jq -r --arg t "[PR #$PR_NUMBER feedback]" '.[] | select(has("pull_request") | not) | select(.title | startswith($t)) | .number' <<<"$issues" | sort -u)
filed=$(comm -12 <(printf '%s\n' "$linked") <(printf '%s\n' "$open") | grep . | paste -sd' ')
[ -n "$filed" ] || fail "The summary on #$PR_NUMBER links no open issue of its own with the label $ISSUE_LABEL. Count its findings as not filed."

gh api -X DELETE "repos/$REPO/issues/$PR_NUMBER/labels/$FAILED_LABEL" >/dev/null 2>&1 || true
echo "The findings are tracked in: $filed"
