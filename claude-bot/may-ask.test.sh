#!/usr/bin/env bash
# Tests may-ask.sh with a fake `gh`.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
[ "$2" = "repos/o/r/collaborators/$ACTOR/permission" ] || exit 9
case "$PERMISSION" in 404 | 500) echo "gh: no (HTTP $PERMISSION)" >&2; exit 1 ;; *) echo "$PERMISSION" ;; esac
GH
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" GITHUB_OUTPUT="$tmp/output" RUNNER_TEMP="$tmp"
fail=0
# check ACTOR PERMISSION ALLOWED_BOTS ALLOWED_NON_WRITE_USERS WANT: WANT is the answer, or `failed`.
check() {
  local got
  : > "$GITHUB_OUTPUT"
  if REPO=o/r ACTOR="$1" PERMISSION="$2" ALLOWED_BOTS="$3" ALLOWED_NON_WRITE_USERS="$4" "$here/may-ask.sh" > "$tmp/out" 2>&1
  then got=$(sed -n 's/^allowed=//p' "$GITHUB_OUTPUT"); else got=failed; fi
  if [ "$got" != "$5" ]; then echo "FAIL: $*: got $got"; cat "$tmp/out"; fail=1; fi
}
check me admin '' '' true
check me maintain '' '' true
check me write '' '' true
check me read '' '' false
check me none '*' '' false
check me read '' 'you, Me' true
check me read '' '*' true
check me 500 '' '' failed
check claude read claude '' false
check 'claude[bot]' none '' '*' false
check 'claude[bot]' none '' '' false
check 'claude[bot]' none 'other, Claude[bot]' '' true
check 'claude[bot]' none claude '' true
check 'claude[bot]' none my-claude '' false
check 'claude[bot]' none ' * ' '' true
check Copilot 404 '' '' false
check Copilot 404 copilot '' true
exit "$fail"
