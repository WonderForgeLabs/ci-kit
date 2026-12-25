#!/usr/bin/env bash
# Says why a claude-code-action step failed, in Claude's own words. The action
# hides that text, so a rejected login or a used-up quota otherwise looks the
# same as a review that found problems.
#
#   explain-run.sh LABEL      e.g. "Code review"
#
# Reads the action's execution log, and STEP_OUTCOME, the step's true result.
# Writes `reason=<one line>` to $GITHUB_OUTPUT only when something failed. The
# text of a clean run is the review itself, so only the job log gets it, as
# plain text. Always exits 0: it explains, and never decides.
set -uo pipefail

label="${1:?usage: explain-run.sh LABEL}"
log="${CI_KIT_EXECUTION_LOG:-${RUNNER_TEMP:-/tmp}/claude-execution-output.json}"

if [ "${STEP_OUTCOME:-}" = skipped ]; then
  echo "$label did not run."
  exit 0
fi
if [ ! -s "$log" ]; then
  echo "$label left no execution log: the action skipped itself, or failed before Claude started."
  exit 0
fi
result=$(jq -c '[.[] | select(.type == "result")] | last // empty' "$log" 2>/dev/null || true)
if [ -z "$result" ]; then
  echo "$label left no result message in its execution log."
  exit 0
fi

IFS=$'\t' read -r is_error subtype turns cost < <(jq -r '[(.is_error // false), (.subtype // "?"), (.num_turns // 0), (.total_cost_usd // 0)] | map(tostring) | @tsv' <<<"$result")
summary="subtype=$subtype is_error=$is_error num_turns=$turns total_cost_usd=$cost"
echo "$summary"

# A pull request can steer this text, so no line of it may run as a workflow
# command: control characters go, and commands are off while it prints.
stop=$(openssl rand -hex 16)
echo "::stop-commands::$stop"
jq -r '((.result // "") | tostring | .[0:2000]), ((.permission_denials // [])[]
  | "permission denied: \(.tool_name // "?"): \(.tool_input | tostring | .[0:300])")
  | gsub("[\r\u0000-\u0008\u000b-\u001f\u007f]"; " ")' <<<"$result" 2>/dev/null | sed 's/^/| /'
echo "::$stop::"

if [ "$is_error" != true ] && [ "$subtype" = success ]; then
  [ "${STEP_OUTCOME:-success}" = success ] && exit 0
  text="Claude finished cleanly, but claude-code-action failed the step. A missing structured answer looks like this. Its own error is earlier in the job log."
else
  # An errored `success` carries `.result`. The error subtypes carry `.errors`.
  text=$(jq -r 'if ((.result // "") | tostring | length) > 0 then .result else ((.errors // []) | map(tostring) | join("; ")) end' <<<"$result" 2>/dev/null || true)
  [ -n "$text" ] || text="(the result message has no error text)"
  if [ "$turns" = 1 ] && [ "$cost" = 0 ]; then
    text="$text (Nothing was billed: the first request was refused, so this is the login or its quota, not this pull request.)"
  fi
fi
text=$(tr '\n\r' '  ' <<<"$text" | tr -d '\000-\010\013\014\016-\037\177' | head -c 900)

# A usage limit is named in the error itself, so that whatever rotates the login finds
# the run by its errors. Only when it is the whole message: a run can print anything else.
limit=$(jq -r '.result // "" | strings | select(test("^You[\u0027\u2019]ve hit your [A-Za-z0-9 -]{0,30}limit( [^ ] resets [A-Za-z0-9,:/_+ -]{1,40}[(][A-Za-z0-9/_+-]{1,40}[)])?$"))' <<<"$result" 2>/dev/null || true)
if [ "$is_error" = true ] && [ -n "$limit" ]; then
  echo "::error::$label did not complete: $limit"
else
  echo "::error::$label did not complete. See the job summary."
fi
{
  echo "### $label did not complete"
  echo
  echo "\`$summary\`"
  echo
  printf '    %s\n' "$text"
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
printf 'reason=%s\n' "$text" >> "$GITHUB_OUTPUT"
