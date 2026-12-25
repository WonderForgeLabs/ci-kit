#!/usr/bin/env bash
# Fails unless every linter in RESULTS ("<linter> <outcome>" lines) succeeded or was
# skipped. Any other word fails too, so an outcome that is missing is not a pass.
set -euo pipefail
failed=()
while read -r linter outcome; do
  [ -n "$linter" ] || continue
  echo "$linter: ${outcome:-no result}"
  [ "$outcome" = success ] || [ "$outcome" = skipped ] || failed+=("$linter")
done <<<"${RESULTS:?}"
if [ "${#failed[@]}" -gt 0 ]; then
  echo "::error::Failed: ${failed[*]}. The step of each one lists what it found."
  exit 1
fi
