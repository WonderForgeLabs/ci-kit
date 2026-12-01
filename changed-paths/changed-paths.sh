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
# Inputs: EVENT_NAME, QUEUE_BASE. Adapted from eh-homelab/ScadBuddy.
set -euo pipefail
case "${EVENT_NAME:-}" in
  pull_request)
    git rev-parse -q --verify 'HEAD^2' >/dev/null
    git diff --name-only --no-renames 'HEAD^1' HEAD
    ;;
  merge_group)
    test -n "${QUEUE_BASE:-}"
    git fetch -q --depth=1 origin "$QUEUE_BASE"
    git diff --name-only --no-renames "$QUEUE_BASE" HEAD
    ;;
  *)
    exit 1
    ;;
esac
