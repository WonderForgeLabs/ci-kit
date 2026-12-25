#!/usr/bin/env bash
# Tests render-prompt.sh, find-summary.sh, explain-run.sh and install-tool.sh,
# with fake `gh` and `curl` commands.
# shellcheck disable=SC2016 # literal $ and backticks are the test data
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
passed=0
failed=0
check() { # $1 name, $2 want, $3 got
  if [ "$2" = "$3" ]; then passed=$((passed + 1)); else failed=$((failed + 1)); printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$1" "$2" "$3"; fi
}
has() { # $1 name, $2 text, $3 in
  if grep -qF -- "$2" <<<"$3"; then passed=$((passed + 1)); else failed=$((failed + 1)); printf 'FAIL %s: no "%s" in:\n%s\n' "$1" "$2" "$3"; fi
}
lacks() { if grep -qF -- "$2" <<<"$3"; then failed=$((failed + 1)); echo "FAIL $1: found '$2'"; else passed=$((passed + 1)); fi; }

# render-prompt.sh
render="$here/render-prompt.sh"
echo 'a {{ABOUT}} b {{FOCUS}} c {{ABOUT}}' > "$tmp/t.md"
check 'fills each placeholder once, and leaves the values as written' \
  'a x & \1 {{FOCUS}} b $(id) c x & \1 {{FOCUS}}' "$(ABOUT='x & \1 {{FOCUS}}' FOCUS='$(id)' "$render" "$tmp/t.md")"
ABOUT=x "$render" "$tmp/t.md" >/dev/null 2>&1; check 'an empty value fails' 1 $?
echo '{{NOPE}}' > "$tmp/u.md"
NOPE=x "$render" "$tmp/u.md" >/dev/null 2>&1; check 'an unknown placeholder fails' 1 $?
for p in review resume gate; do
  out=$(REPO=o/r PR_NUMBER=5 HEAD_SHA=abc SUMMARY_ID=77 PATHS=all ABOUT=about FOCUS=focus KIT=/kit KIT_VERSION=1.2.3 "$render" "$here/prompts/$p.md"); rc=$?
  check "the $p prompt renders" 0 "$rc"
  lacks "the $p prompt has no hole" '{{' "$out"
  if [ "$p" = review ]; then has 'the review prompt names the kit' 'is in `/kit`' "$out"; has 'and its version' 'v1.2.3' "$out"; fi
  has "the $p prompt has the marker" '<!-- claude-review-sha: abc -->' "$out"
done
out=$(REPO=o/r PR_NUMBER=5 ISSUE_LABEL=pr-feedback MARKER='[follow-up-issues-run-1-1]: #' INSTRUCTIONS=about \
  "$render" "$here/../follow-up-issues/prompt.md"); rc=$?
check 'the follow-up-issues prompt renders' 0 "$rc"
lacks 'the follow-up-issues prompt has no hole' '{{' "$out"
has 'the follow-up-issues prompt has the marker' '[follow-up-issues-run-1-1]: #' "$out"
has 'the follow-up-issues prompt has the label' '--label pr-feedback' "$out"

# find-summary.sh
cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
cat "$FAKE_COMMENTS"
GH
sha=$(printf 'a%.0s' $(seq 40))
find_summary() { PATH="$tmp/bin:$PATH" FAKE_COMMENTS="$1" REPO=o/r PR_NUMBER=5 HEAD_SHA="$sha" "$here/find-summary.sh" 2>/dev/null; echo ":$?"; }
review='{"id":7,"user":{"login":"claude[bot]"},"created_at":"2026-01-01T00:00:00Z","body":"<!-- claude-review-sha: '"$sha"' -->"}'
echo "[]
[$review]" > "$tmp/two-pages.json"
chmod +x "$tmp/bin/gh"
check 'finds the summary on a later page' $'7\n:0' "$(find_summary "$tmp/two-pages.json")"
echo '[]' > "$tmp/none.json"
check 'no summary is 1' ':1' "$(find_summary "$tmp/none.json")"
check 'unreadable comments are 3, not "none"' ':3' "$(find_summary "$tmp/missing.json")"

# explain-run.sh
explain() { # $1 the log, $2 the step outcome; prints the log, then the output file
  : > "$tmp/out"
  printf '%s' "$1" > "$tmp/log.json"
  CI_KIT_EXECUTION_LOG="$tmp/log.json" STEP_OUTCOME="$2" GITHUB_OUTPUT="$tmp/out" GITHUB_STEP_SUMMARY="$tmp/summary" "$here/explain-run.sh" 'Code review'
  echo "rc=$?"; echo "OUT $(cat "$tmp/out")"
}
quota='[{"type":"system"},{"type":"result","subtype":"success","is_error":true,"num_turns":1,"total_cost_usd":0,"result":"limit reached\nresets 3am"}]'
out=$(explain "$quota" failure)
has 'gives the error on one line' 'OUT reason=limit reached resets 3am' "$out"
has 'says that nothing was billed' 'the login or its quota' "$out"
out=$(explain '[{"type":"result","subtype":"error_max_turns","is_error":true,"num_turns":9,"total_cost_usd":1,"errors":["too many turns"]}]' failure)
has 'reads .errors' 'reason=too many turns' "$out"
clean='[{"type":"result","subtype":"success","is_error":false,"num_turns":3,"total_cost_usd":1,"result":"::error::x","permission_denials":[{"tool_name":"Bash","tool_input":{"command":"sed"}}]}]'
out=$(explain "$clean" success)
check 'a clean run gives no reason' 'OUT ' "$(tail -n 1 <<<"$out")"
has 'names a denied tool' '| permission denied: Bash' "$out"
check 'text from the run is never a workflow command' 0 "$(grep -c '^::error::x' <<<"$out")"
out=$(explain "$clean" failure)
has 'a clean run whose step failed still has a reason' 'reason=Claude finished cleanly' "$out"
limited() { jq -nc --arg r "$1" --argjson e "$2" '[{type: "result", subtype: "success", is_error: $e, num_turns: 1, total_cost_usd: 0, result: $r}]'; }
hit="You've hit your 5-hour limit · resets 8:20pm (UTC)"
has 'names a usage limit in the error' "::error::Code review did not complete: $hit" "$(explain "$(limited "$hit" true)" failure)"
curly=$'You\xe2\x80\x99ve hit your weekly limit'
has 'names a limit without a time' "complete: $curly" "$(explain "$(limited "$curly" true)" failure)"
for text in "$hit
::warning::x" "I read: $hit" "$hit and more"; do
  has 'other text stays out of the error' '::error::Code review did not complete. See' "$(explain "$(limited "$text" true)" failure)"
done
has 'an empty log is not an error' 'rc=0' "$(explain '' failure)"
has 'a log that is not JSON is not an error' 'rc=0' "$(explain 'x' failure)"

# install-tool.sh. The fake curl serves $FAKE_WEB/<last part of the URL>, after
# $FAKE_WEB/fail-count answers of HTTP 503.
cat > "$tmp/bin/curl" <<'CURL'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do
  case "$1" in -o) out="$2"; shift ;; -D) hdr="$2"; shift ;; -w | --connect-timeout | --max-time) shift ;; -*) ;; *) url="$1" ;; esac
  shift
done
echo "$url" >> "$FAKE_WEB/log"
: > "$hdr"
n=$(cat "$FAKE_WEB/fail-count" 2>/dev/null || echo 0)
if [ "$n" -gt 0 ]; then echo $((n - 1)) > "$FAKE_WEB/fail-count"; printf 503; exit 0; fi
if [ -f "$FAKE_WEB/${url##*/}" ]; then cp "$FAKE_WEB/${url##*/}" "$out"; printf 200; else printf 404; fi
CURL
chmod +x "$tmp/bin/curl"
export FAKE_WEB="$tmp/web"
mkdir -p "$FAKE_WEB" "$tmp/actions/anthropics/claude-code-action/abc/src/entrypoints"
echo 'const claudeCodeVersion = "9.8.7";' > "$tmp/actions/anthropics/claude-code-action/abc/src/entrypoints/run.ts"
printf '#!/bin/sh\necho 9.8.7\n' > "$FAKE_WEB/claude"
sum=$(sha256sum "$FAKE_WEB/claude" | cut -d' ' -f1)
manifest() { echo "{\"platforms\":{\"linux-x64\":{\"checksum\":\"$1\"},\"linux-arm64\":{\"checksum\":\"$1\"}}}" > "$FAKE_WEB/manifest.json"; }
install() { # prints the log, then the output file
  : > "$tmp/out"; : > "$FAKE_WEB/log"
  PATH="$tmp/bin:$PATH" CI_KIT_ACTIONS_DIR="$tmp/actions" CI_KIT_DELAY=0 CI_KIT_BUDGET="${1:-60}" RUNNER_TEMP="$tmp/run" GITHUB_OUTPUT="$tmp/out" "$here/install-tool.sh" claude
  echo "rc=$?"; echo "OUT $(cat "$tmp/out")"
}
mkdir "$tmp/run"
manifest "$sum"
has 'installs the pinned version' "OUT path=$tmp/run/ci-kit-claude/claude" "$(install)"
has 'asks for the version that the action names' '/9.8.7/' "$(cat "$FAKE_WEB/log")"
echo 2 > "$FAKE_WEB/fail-count"
has 'retries a 503' 'OUT path=' "$(install)"
manifest "$(printf 'c%.0s' $(seq 64))"
out=$(install)
has 'a wrong checksum gives up' 'failed its checksum' "$out"
check 'and hands over no binary' 'OUT ' "$(tail -n 1 <<<"$out")"
has 'and does not fail the step' 'rc=0' "$out"
rm "$FAKE_WEB/manifest.json"
has 'a 404 gives up at once' 'manifest' "$(install)"
check 'after one request' 1 "$(wc -l < "$FAKE_WEB/log" | tr -d ' ')"
mkdir -p "$tmp/actions/anthropics/claude-code-action/def/src/entrypoints"
echo 'const claudeCodeVersion = "1.1.1";' > "$tmp/actions/anthropics/claude-code-action/def/src/entrypoints/run.ts"
has 'two versions are ambiguous' "Could not read the action's Claude Code version" "$(install)"

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
