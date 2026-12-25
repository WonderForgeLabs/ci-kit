#!/usr/bin/env bash
# Tests carry-status.sh with a fake `gh` that answers from files and logs each write.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *"/rules/branches/release%2F1 "*) cat "$FAKE/strategy" ;;
  *"-X POST"*) echo "$*" >> "$FAKE/writes"; [ ! -e "$FAKE/deny" ] ;;
  *"/pulls/7 "*) cat "$FAKE/head" ;;
  *"/commits/$HEAD/statuses"*) cat "$FAKE/statuses" ;;
  *) echo "unexpected gh $*" >&2; exit 99 ;;
esac
GH
chmod +x "$tmp/bin/gh"
HEAD=$(printf 'a%.0s' $(seq 40))
export PATH="$tmp/bin:$PATH" HEAD FAKE="$tmp"
fail=0
# check NAME WANT_STATUS WANT_WRITES [VAR=value...]: WANT_WRITES is "context=state ..."
check() {
  local name="$1" want="$2" writes="$3" got=0 wrote
  shift 3
  : > "$tmp/writes"
  env REPO=o/r QUEUE_SHA=q BASE_REF=refs/heads/release/1 QUEUE_REF=refs/heads/gh-readonly-queue/release/1/pr-7-0123abc CONTEXTS=review "$@" \
    "$here/carry-status.sh" > "$tmp/out" 2>&1 || got=$?
  wrote=$(sed -E 's/.*statuses\/(\S+) -f state=(\S+) -f context=(.+) -f description=.*/\1:\3=\2/' "$tmp/writes" | paste -sd' ')
  if [ "$got" != "$want" ] || [ "$wrote" != "$writes" ]; then
    echo "FAIL: $name: exit $got '$wrote', want $want '$writes'"; cat "$tmp/out"; fail=1
  fi
}
echo "$HEAD" > "$tmp/head"
echo ALLGREEN > "$tmp/strategy"
# Two pages, newest first: the old success of `flaky` does not count.
echo '[{"context":"flaky","state":"failure"},{"context":"review","state":"success"}][{"context":"flaky","state":"success"},{"context":"a b","state":"success"}]' > "$tmp/statuses"
check 'a success is carried' 0 'q:review=success'
check 'several, with spaces and blank lines' 0 'q:review=success q:a b=success' CONTEXTS=$'\n  review\n\na b\n'
check 'the newest one counts' 1 'q:flaky=failure' CONTEXTS=flaky
check 'one failure does not hide the rest' 1 'q:flaky=failure q:review=success' CONTEXTS=$'flaky\nreview'
check 'a missing status is a failure' 1 'q:nope=failure' CONTEXTS=nope
check 'a branch with no number' 1 'q:review=failure' QUEUE_REF=refs/heads/main
check 'no contexts' 1 '' CONTEXTS=$'\n'
printf 'ALLGREEN\nHEADGREEN\n' > "$tmp/strategy"
check 'a queue that merges failing pull requests' 1 'q:review=failure'
rm "$tmp/strategy"; check 'a queue whose settings cannot be read' 1 'q:review=failure'
echo null > "$tmp/strategy"; check 'a queue that does not say' 1 'q:review=failure'
: > "$tmp/strategy"; check 'a queue that no ruleset sets' 1 'q:review=failure'
check 'and that a person checked' 0 'q:review=success' QUEUE_CHECKED=true
echo HEADGREEN > "$tmp/strategy"; check 'which does not count for one that can be read' 1 'q:review=failure' QUEUE_CHECKED=true
echo ALLGREEN > "$tmp/strategy"
touch "$tmp/deny"; check 'a status that cannot be published fails' 1 'q:review=success'; rm "$tmp/deny"
rm "$tmp/statuses"; check 'statuses that cannot be read' 1 'q:review=failure'
rm "$tmp/head"; check 'a pull request that cannot be read' 1 'q:review=failure'
grep -q 'description=Could not read the head of #7' "$tmp/writes" || { echo 'FAIL: the status does not say why'; fail=1; }
check 'not in a queue' 1 '' QUEUE_SHA=
exit "$fail"
