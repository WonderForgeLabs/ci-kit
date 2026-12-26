#!/usr/bin/env bash
# Tests unlabel.sh against a fake `gh` that logs its calls.
# shellcheck disable=SC2016 # the fake expands them, not this script
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/broken"
printf '#!/usr/bin/env bash\necho "$*" >> "$CALLS"\nexit "${GH_EXIT:-0}"\n' > "$tmp/bin/gh"
printf '#!/usr/bin/env bash\nexit 127\n' > "$tmp/broken/jq"
chmod +x "$tmp/bin/gh" "$tmp/broken/jq"
export CALLS="$tmp/calls"
passed=0
failed=0

expect() { # $1 name, $2 the calls to gh, $3 the output, then VAR=value...
  local name="$1" calls="$2" text="$3" out code=0
  shift 3
  : > "$CALLS"
  out=$(env PATH="$tmp/bin:$PATH" REPO=o/r PR_NUMBER=5 "$@" "$here/unlabel.sh" 2>&1) || code=$?
  if [ "$code" -eq 0 ] && [ "$(cat "$CALLS")" = "$calls" ] && [ "$out" = "$text" ]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    printf 'FAIL %s: exit %s\n%s\n%s\n' "$name" "$code" "$out" "$(cat "$CALLS")"
  fi
}
labels='api -X DELETE repos/o/r/issues/5/labels'

expect 'a plain label' "$labels/follow-ups" '' LABEL=follow-ups
expect 'a label with a colon, a space and a slash' "$labels/claude%3A%20follow%2Fups" '' LABEL='claude: follow/ups'
expect 'no label' '' '' LABEL=
expect 'a call that fails is a warning' "$labels/x" '::warning::Could not take the label x off #5' LABEL=x GH_EXIT=1
expect 'no jq never takes off every label' '' '::warning::Could not take the label x off #5' LABEL=x PATH="$tmp/broken:$tmp/bin:$PATH"

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
