#!/usr/bin/env bash
# The body of a required "CI gate" job: decides from each upstream job's result,
# and whether this change required that job, if the gate passes.
#
# Reads one check per line on stdin:
#
#   <required> <result> <label...>
#
#   required  true when this change needed the job (from select-lanes), else false
#   result    needs.<job>.result: success, failure, cancelled or skipped
#   label     a name for the log; the rest of the line
#
# A check passes on `success`, or on `skipped` when it was not required.
# Everything else fails, and so does a malformed line: a `required` that is not
# exactly true or false (an empty `$(...)`, a typo) must not read as "not
# required". No checks at all also fails: a gate that asserts nothing is not a
# gate.
#
# Why: GitHub counts a skipped required check as passing, and a gate that takes
# every `skipped` as a pass lets a job that should have run vanish with the gate
# still green. Run the gate job with `if: ${{ !cancelled() }}` so an upstream
# failure does not skip the gate itself.
#
# Exit 0 pass, 1 a check failed, 2 malformed input. Adapted from
# eh-homelab/ScadBuddy's CI Summary.
set -uo pipefail

failed=0
count=0
n=0
while IFS= read -r line || [ -n "$line" ]; do
  n=$((n + 1))
  [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
  if ! [[ "$line" =~ ^[[:space:]]*([^[:space:]]+)[[:space:]]+([^[:space:]]+)[[:space:]]+(.*[^[:space:]])[[:space:]]*$ ]]; then
    echo "::error::gate-assert: line $n is not '<required> <result> <label>': $line"
    exit 2
  fi
  required="${BASH_REMATCH[1]}" result="${BASH_REMATCH[2]}" label="${BASH_REMATCH[3]}"
  case "$required" in
    true | false) ;;
    *)
      echo "::error::gate-assert: line $n: required must be true or false, got '$required' ($label)"
      exit 2
      ;;
  esac
  count=$((count + 1))
  if [ "$result" = success ]; then
    echo "  ok       $label"
  elif [ "$result" = skipped ] && [ "$required" = false ]; then
    echo "  skipped  $label (this change does not need it)"
  elif [ "$result" = skipped ]; then
    echo "::error::$label was skipped, but this change needs it"
    failed=1
  else
    echo "::error::$label concluded '$result'"
    failed=1
  fi
done

if [ "$count" -eq 0 ]; then
  echo "::error::gate-assert: no checks given"
  exit 2
fi
if [ "$failed" -ne 0 ]; then
  echo "::error::The gate failed. See the job results above."
  exit 1
fi
echo "All required jobs succeeded."
