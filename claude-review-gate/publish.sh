#!/usr/bin/env bash
# Publishes the gate's decision as the commit status. Exit 0 only for a pass.
#
# Environment: PASSED (true, or anything else for a failure), TEXT, REPO, PR_NUMBER,
# HEAD_SHA, CONTEXT, RUN_URL, HOLD_LABELS, GH_TOKEN.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"

# Anything but a clean pass is a failure, never a missing status.
if [ "${PASSED:-}" = true ]; then state=success; else state=failure; fi
text="${TEXT:-The gate did not run.}"

# A hold label that came after the decision starts a run of its own, which may have
# published its failure already. This pass would hide it, so read the labels again.
if [ "$state" = success ]; then
  status=0
  held=$("$here/hold.sh") || status=$?
  case "$status" in
    0) state=failure; text="On hold: the label '$held' is on this pull request." ;;
    1) ;;
    *) state=failure; text="The labels could not be read, so this pull request could be on hold." ;;
  esac
fi

echo "$CONTEXT=$state on $HEAD_SHA"
if ! gh api -X POST "repos/$REPO/statuses/$HEAD_SHA" -f state="$state" \
  -f context="$CONTEXT" -f description="${text:0:140}" -f target_url="$RUN_URL" >/dev/null; then
  echo "::error::Could not publish the '$CONTEXT' status. The pull request waits until it is there. Check that the job has 'statuses: write'."
  exit 1
fi
[ "$state" = success ] || { echo "::error::$text"; exit 1; }
