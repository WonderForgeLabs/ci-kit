#!/usr/bin/env bash
# Tests verify.sh with a fake `gh` that answers from files and logs its calls.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" >> "$FAKE/calls"
case "$*" in
  *"/comments?"*) cat "$FAKE/comments" ;;
  *"repos/o/r.x/issues -f labels=feedback -f state=open"*) cat "$FAKE/issues" ;;
esac
GH
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" FAKE="$tmp"
marker='[run-77-1]: #'
fail=0
# check NAME WANT_STATUS WANT_TEXT COMMENT [VAR=value...]: COMMENT '' is none, DOWN a failed read.
# A failure must put the label on, and a success must take it off.
check() {
  local name="$1" want="$2" text="$3" got=0 on=0 off=1
  jq -nc --arg b "$4" '[{body: "other #9"}, {body: null}] + (if $b == "" then [] else [{body: $b}] end) | map(.user.login = "'"${AUTHOR:-claude[bot]}"'")' > "$tmp/comments"
  # Two pages, as --paginate prints them. 13 is a pull request.
  local own='"title":"[PR #5 feedback] x"'
  echo "[{\"number\":9,$own},{\"number\":13,$own,\"pull_request\":{}},{\"number\":14,\"title\":\"[PR #55 feedback] x\"}][{\"number\":12,$own}]" > "$tmp/issues"
  if [ "$4" = DOWN ]; then rm "$tmp/comments"; fi
  shift 4
  : > "$tmp/calls"
  env REPO=o/r.x PR_NUMBER=5 MARKER="$marker" ISSUE_LABEL=feedback FAILED_LABEL=failed:x "$@" "$here/verify.sh" > "$tmp/out" 2>&1 || got=$?
  if grep -qF 'issues/5/labels -f labels[]=failed:x' "$tmp/calls"; then on=1; fi
  if grep -qF -- '-X DELETE repos/o/r.x/issues/5/labels/failed%3Ax' "$tmp/calls"; then off=0; fi
  if [ "$got$on$off" != "$want$want$want" ] || ! grep -qF "$text" "$tmp/out"; then
    echo "FAIL: $name: exit $got, label on $on, not taken off $off, want $want for all, and '$text':"; cat "$tmp/out"; fail=1
  fi
}
check 'no summary' 1 'posted no summary' ''
check "another run's summary" 1 'posted no summary' '[run-76-1]: # filed #12'
AUTHOR=me check "a person's comment with the marker" 1 'posted no summary' "$marker filed #12"
check 'links nothing' 1 'links no open issue' "$marker filed 3 issues"
check 'an issue without the label' 1 'links no open issue' "$marker filed #8"
check "another pull request's issue" 1 'links no open issue' "$marker filed #14"
check 'a longer number' 1 'links no open issue' "$marker filed #120"
check 'only a pull request' 1 'links no open issue' "$marker see #13"
check "another repo's number" 1 'links no open issue' "$marker see o/other#12"
check "a repo's name is no pattern" 1 'links no open issue' "$marker see o/rrx#12"
check "another repo's URL" 1 'links no open issue' "$marker https://github.com/o/other/issues/12"
check 'comments that cannot be read' 1 'Could not read' DOWN
check 'no prompt' 1 'did not start' "$marker filed #12" PROMPT_OUTCOME=skipped STEP_OUTCOME=skipped
check 'Claude did not finish' 1 'did not finish' "$marker filed #12" STEP_OUTCOME=cancelled
check 'a number, on page two' 0 'tracked in: 12' "$marker filed #12"
check 'a URL' 0 'tracked in: 9' "$marker [x](https://github.com/o/r.x/issues/9)"
check 'a full reference' 0 'tracked in: 12' "$marker see o/r.x#12."
check 'several, one without the label' 0 'tracked in: 12 9' "$marker #9 #12 #8"
exit "$fail"
