#!/usr/bin/env bash
# Prints the paths this change touches, one per line, for select-lanes.sh.
#
# A pull_request reads its merge commit against the base: check out with
# fetch-depth: 2. A merge_group reads its commit against QUEUE_BASE
# (github.event.merge_group.base_sha). Any other event, or a diff that cannot
# be computed, exits non-zero: the caller then runs every lane.
#
# --no-renames: a rename prints its old path too, so a file moved out of a tree
# (backend/x.py to docs/x.md) still selects that tree's lanes.
#
# Quoted paths: git prints a path with a control character, a double quote or
# a backslash in it as a C-quoted string ("backend/a\"b.py"). That string does
# not match `^backend/`, so the lane would be skipped, and a gate that selects
# lanes the same way would agree. So any quoted path fails, and the caller runs
# every lane. core.quotePath=false keeps plain non-ASCII names (café.py)
# unquoted, so they select their lanes as usual.
#
# Inputs: EVENT_NAME, QUEUE_BASE. Adapted from eh-homelab/ScadBuddy.
set -euo pipefail
git_diff() { git -c core.quotePath=false diff --name-only --no-renames "$@"; }
case "${EVENT_NAME:-}" in
  pull_request)
    git rev-parse -q --verify 'HEAD^2' >/dev/null
    paths=$(git_diff 'HEAD^1' HEAD)
    ;;
  merge_group)
    test -n "${QUEUE_BASE:-}"
    git fetch -q --depth=1 origin "$QUEUE_BASE"
    paths=$(git_diff "$QUEUE_BASE" HEAD)
    ;;
  *)
    exit 1
    ;;
esac
if grep -q '^"' <<<"$paths"; then
  echo "changed-paths: a path needs quoting; every lane runs" >&2
  exit 1
fi
if [ -n "$paths" ]; then printf '%s\n' "$paths"; fi
