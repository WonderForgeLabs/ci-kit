#!/usr/bin/env bash
# Tests gate.sh against a fake `gh` that answers from files and logs each write.
# shellcheck disable=SC2016 # literal backticks are the expected text
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
# Reads: $FAKE/<name>.json, or a failure when that file is missing.
args="$*"
case "$args" in
  *"-X POST"* | *"-X PATCH"*) echo "${GH_TOKEN:-none} $args" >> "$FAKE/writes"; [ ! -e "$FAKE/deny-writes" ] ;;
  *"/check-runs"*) cat "$FAKE/checks.json" ;;
  *"/files?"*) jq -r '.[].filename' "$FAKE/files.json" ;;
  *"/comments?"*) cat "$FAKE/comments.json" ;;
  *"/pulls/"*"--jq .labels[].name"*)
    jq -r '.labels[]?.name' "$FAKE/pull.json" || exit
    [ ! -e "$FAKE/labels-read" ] || echo do-not-merge
    [ ! -e "$FAKE/label-comes-late" ] || mv "$FAKE/label-comes-late" "$FAKE/labels-read" ;;
  *"/pulls/"*) jq -r '[.state, (.merged_at != null), (.head.repo.full_name // "none"), .head.sha] | @tsv' "$FAKE/pull.json" ;;
  *) echo "unexpected gh $args" >&2; exit 99 ;;
esac
GH
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"

SHA=$(printf 'a%.0s' $(seq 40))
OLD=$(printf 'b%.0s' $(seq 40))
passed=0
failed=0

fresh() { # a new case: a reviewed, open, same-repo pull request
  FAKE=$(mktemp -d "$tmp/case.XXXX"); export FAKE
  summary "$SHA"
  echo '[{"filename":"src/a.sh"}]' > "$FAKE/files.json"
  echo "{\"state\":\"open\",\"merged_at\":null,\"head\":{\"sha\":\"$SHA\",\"repo\":{\"full_name\":\"o/r\"}}}" > "$FAKE/pull.json"
  : > "$FAKE/writes"
}
summary() { # $1 the SHA that the posted review carries
  jq -n --arg sha "$1" '[{id: 7, user: {login: "claude[bot]"}, created_at: "2026-01-01T00:00:00Z",
    body: "## Blocking\nNone.\n<!-- claude-review-sha: \($sha) -->"}]' > "$FAKE/comments.json"
}
sticky() { jq '. + [{id: 9, user: {login: "bot", type: "Bot"}, created_at: "2026-01-01T00:00:00Z", body: "<!-- merge-gate-sticky -->\nold"}]' \
  "$FAKE/comments.json" > "$FAKE/c" && mv "$FAKE/c" "$FAKE/comments.json"; }
result() { # $1 a jq edit of a clean pass
  jq -cn --arg sha "$SHA" '{head_sha: $sha, gate_only: false, review_outcome: "success", review_ran: true,
    review_error: "", gate_outcome: "success", gate_error: "",
    verdict: {verdict: "pass", reason: "none open", docs_count: 0, non_blocking_count: 0, outstanding_findings: []}}
    | '"${1:-.}"
}
expect() { # $1 name, $2 exit status, $3 text in the output or the writes ('' for any), then VAR=value...
  local name="$1" want="$2" text="$3" out got
  shift 3
  : > "$FAKE/output"
  out=$(env GITHUB_OUTPUT="$FAKE/output" REPO=o/r PR_NUMBER=5 HEAD_SHA="$SHA" GITHUB_API_TOKEN=api COMMENT_TOKEN=comment DEFAULT_BRANCH=main \
    GITHUB_WORKFLOW_REF="o/r/.github/workflows/review.yml@refs/heads/x" "$@" "$here/gate.sh" 2>&1)
  got=$?
  if [ "$got" -eq "$want" ] && grep -qF -- "$text" <<<"$out$(cat "$FAKE/writes")"; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    printf 'FAIL %s: exit %s, want %s with "%s"\n%s\n%s\n' "$name" "$got" "$want" "$text" "$out" "$(cat "$FAKE/writes")"
  fi
}
no_write() { # $1 name, $2 text that must not be written
  if grep -qF -- "$2" "$FAKE/writes"; then failed=$((failed + 1)); echo "FAIL $1: wrote $(cat "$FAKE/writes")"; else passed=$((passed + 1)); fi
}

fresh; expect 'a clean review passes' 0 '' RESULT="$(result)"
no_write 'a pass with no earlier failure posts no comment' '/comments'
fresh; sticky; expect 'a pass updates the earlier failure' 0 'comments/9' RESULT="$(result)"

fresh; sticky; jq '. + [{id: 10, user: {login: "someone", type: "User"}, body: "<!-- merge-gate-sticky -->"}]' "$FAKE/comments.json" > "$FAKE/c" && mv "$FAKE/c" "$FAKE/comments.json"
expect "a person's comment with the marker is left alone" 0 'comments/9' RESULT="$(result)"
no_write "a person's comment with the marker is never edited" 'comments/10'

# described NAME TEXT: the commit status's description after the last case.
described() {
  local got
  got=$(sed -n 's/^text=//p' "$FAKE/output" | tail -n 1)
  if [ "$got" = "$2" ]; then passed=$((passed + 1)); else failed=$((failed + 1)); echo "FAIL $1: described as '$got', want '$2'"; fi
}
fresh; expect 'a pass' 0 '' RESULT="$(result)"
described 'a pass' 'Blocking review findings are settled.'
fresh; expect 'a skip reason on two lines' 0 '' SKIP_REASON=$'one\ntwo=x'
described 'a skip reason on two lines' 'one two=x'

# Fail closed.
fresh; expect 'no result at all' 1 'did not finish' RESULT=
described 'a failure' 'Blocking review findings are open, or the review did not finish.'
fresh; expect 'a result that is not JSON' 1 'did not finish' RESULT='{"verdict":'
fresh; expect 'a result that is not an object' 1 'did not finish' RESULT='"pass"'
fresh; expect 'a result for another commit' 1 'is for' RESULT="$(result ".head_sha = \"$OLD\"")"
fresh; expect 'the review failed' 1 'quota used up' RESULT="$(result '.review_outcome = "failure" | .review_error = "quota used up"')"
fresh; expect 'the review was cancelled' 1 'did not finish' RESULT="$(result '.review_outcome = "cancelled"')"
fresh; expect 'the review step was skipped' 1 'did not finish' RESULT="$(result '.review_outcome = "skipped"')"
fresh; summary "$OLD"; expect 'only an older commit was reviewed' 1 'no summary for' RESULT="$(result)"
fresh; rm "$FAKE/comments.json"; expect 'the comments cannot be read' 1 'could not be confirmed' RESULT="$(result)"
fresh; expect 'the classification failed' 1 'could not be classified' RESULT="$(result '.gate_outcome = "failure"')"
fresh; expect 'no verdict' 1 'no verdict' RESULT="$(result '.verdict = null')"
fresh; expect 'an unknown verdict' 1 'no verdict' RESULT="$(result '.verdict.verdict = "maybe"')"
fresh; expect 'a pass that lists an open finding' 1 'still listed' RESULT="$(result '.verdict.outstanding_findings = [{title: "t", fix_kind: "decision"}]')"
for odd in '["SQL injection"]' '{"a": "x"}' '[{"title": "t", "fix_kind": "decision"}, "x"]' null; do
  fresh; expect "findings that are $odd" 1 'could not be read' RESULT="$(result ".verdict.outstanding_findings = $odd")"
done
fresh; expect 'a fail verdict names the finding' 1 '- [high] [decision] SQL injection' \
  RESULT="$(result '.verdict |= (.verdict = "fail" | .outstanding_findings = [{title: "SQL injection", severity: "high", fix_kind: "decision"}])')"
fresh; touch "$FAKE/deny-writes"; expect 'a comment that cannot be posted does not change the decision' 1 'Could not post' RESULT="$(result '.verdict.verdict = "fail"')"

# The workflow-validation skip.
fresh; expect 'the skip fails for a branch that is only behind' 1 'behind the default branch' RESULT="$(result '.review_ran = false')"
fresh; echo '[{"filename":".github/workflows/review.yml"}]' > "$FAKE/files.json"
expect 'the skip fails for the pull request that edits the workflow, and says what to do' 1 'by hand from the default branch' RESULT="$(result '.review_ran = false')"
fresh; echo '[{"filename":"x/.github/workflows/review.yml"}]' > "$FAKE/files.json"
expect 'a file that only ends like the workflow does not count' 1 'behind' RESULT="$(result '.review_ran = false')"
fresh; rm "$FAKE/files.json"; expect 'the skip fails when the files cannot be read' 1 'could not be read' RESULT="$(result '.review_ran = false')"

# Gate only.
fresh; expect 'gate-only grades the posted review' 0 '' RESULT="$(result '.gate_only = true | .review_outcome = "skipped" | .review_ran = false')"
fresh; summary "$OLD"; expect 'gate-only still needs a review of this commit' 1 'no summary' \
  RESULT="$(result '.gate_only = true | .review_outcome = "skipped" | .review_ran = false')"

fresh; expect 'a skip reason passes with nothing graded' 0 'Not graded' SKIP_REASON='Dependabot' RESULT=
no_write 'a skip writes nothing' 'api'
described 'a skip' Dependabot

# A hold comes first.
held() { jq --arg l "$1" '.labels = [{name: "bug"}, {name: $l}]' "$FAKE/pull.json" > "$FAKE/p" && mv "$FAKE/p" "$FAKE/pull.json"; }
hold=$'do not merge \ndo-not-merge\n'
fresh; held 'do-not-merge'; expect 'a hold label fails a clean review' 1 'holds this pull request' HOLD_LABELS="$hold" RESULT="$(result)"
described 'a hold' "On hold: the label 'do-not-merge' is on this pull request."
fresh; held 'Do Not Merge'; expect 'a hold label also beats a reason to skip' 1 'holds this pull request' HOLD_LABELS="$hold" SKIP_REASON=Dependabot
fresh; held 'do not merge yet'; expect 'another label is no hold' 0 '' HOLD_LABELS="$hold" RESULT="$(result)"
fresh; expect 'no labels at all is no hold' 0 '' HOLD_LABELS="$hold" RESULT="$(result)"
fresh; held 'do-not-merge'; expect 'the hold can be turned off' 0 '' HOLD_LABELS=$'\n' RESULT="$(result)"
fresh; rm "$FAKE/pull.json"; expect 'labels that cannot be read fail' 1 'could be on hold' HOLD_LABELS="$hold" SKIP_REASON=Dependabot

# The first read of the labels finds nothing, the next one the label.
fresh; sticky; touch "$FAKE/label-comes-late"
expect 'a hold label that comes while the gate decides' 1 'holds this pull request' HOLD_LABELS="$hold" RESULT="$(result)"
no_write 'and the comment never says that the gate passes' 'Merge gate passing'

fresh; expect 'no changed file in the reviewed paths passes, and says so' 0 'No changed file' \
  RESULT="$(result '.nothing_to_review = true | .review_outcome = "skipped" | .review_ran = false | .gate_outcome = "skipped" | .verdict = null')"
fresh; expect 'and still only for this commit' 1 'is for' RESULT="$(result ".nothing_to_review = true | .head_sha = \"$OLD\"")"

# The optional parts.
open='.verdict |= (.verdict = "fail" | .docs_count = 1 | .outstanding_findings = [{title: "m", fix_kind: "mechanical"}, {title: "d", fix_kind: "decision"}])'
fresh; expect 'mechanical fixes start the fix workflow' 1 'workflows/fix.yml/dispatches' FIX_WORKFLOW=fix.yml RESULT="$(result "$open")"
fresh; echo "{\"state\":\"open\",\"merged_at\":null,\"head\":{\"sha\":\"$SHA\",\"repo\":{\"full_name\":\"fork/r\"}}}" > "$FAKE/pull.json"
expect 'a fork still fails' 1 '' FIX_WORKFLOW=fix.yml RESULT="$(result "$open")"
no_write 'a fork never starts the fix workflow' 'dispatches'
fresh; echo "{\"state\":\"open\",\"merged_at\":null,\"head\":{\"sha\":\"$SHA\",\"repo\":null}}" > "$FAKE/pull.json"
expect 'a deleted fork still fails' 1 '' FIX_WORKFLOW=fix.yml RESULT="$(result "$open")"
no_write 'a deleted fork never starts the fix workflow' 'dispatches'
fresh; expect 'a decision gets its label, with the comment token' 1 'comment api -X POST repos/o/r/issues/5/labels -f labels[]=needs-human' DECISION_LABEL=needs-human RESULT="$(result "$open")"
fresh; expect 'no follow-up label while the pull request is open' 1 'add the `file-it` label' FOLLOW_UP_LABEL=file-it RESULT="$(result "$open")"
no_write 'an open pull request is not labelled' '/labels'
fresh; jq '.state = "closed" | .merged_at = "2026-01-01T00:00:00Z"' "$FAKE/pull.json" > "$FAKE/p" && mv "$FAKE/p" "$FAKE/pull.json"
expect 'a merged pull request has its findings filed' 1 'labels[]=file-it' FOLLOW_UP_LABEL=file-it RESULT="$(result "$open")"

fresh; sticky; echo '{"check_runs":[{"id":1,"status":"completed","conclusion":"success"},{"id":2,"status":"completed","conclusion":"failure"}]}' > "$FAKE/checks.json"
expect 'a pass says that CI is red' 0 'is red for this commit' CI_CHECK='CI Gate' RESULT="$(result)"
fresh; sticky; expect 'a pass says that CI could not be read' 0 'could not be read' CI_CHECK='CI Gate' RESULT="$(result)"

# publish.sh: the status, and a hold that came after the decision.
publish() { # $1 name, $2 exit status, $3 the state, $4 text in the write, then VAR=value...
  local name="$1" want="$2" state="$3" text="$4" out got
  shift 4
  out=$(env REPO=o/r PR_NUMBER=5 HEAD_SHA="$SHA" CONTEXT=claude-review RUN_URL=https://run GH_TOKEN=api "$@" "$here/publish.sh" 2>&1)
  got=$?
  if [ "$got" -eq "$want" ] && grep -F -- "statuses/$SHA -f state=$state " "$FAKE/writes" | grep -F -- "$text" >/dev/null; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    printf 'FAIL %s: exit %s, want %s\n%s\n%s\n' "$name" "$got" "$want" "$out" "$(cat "$FAKE/writes")"
  fi
}
fresh; publish 'a pass is published' 0 success 'description=settled' PASSED=true TEXT=settled HOLD_LABELS="$hold"
fresh; rm "$FAKE/pull.json"; publish 'a pass with no hold labels reads none' 0 success '' PASSED=true TEXT=settled
fresh; publish 'a failure is published' 1 failure 'description=open' PASSED=false TEXT=open HOLD_LABELS="$hold"
fresh; publish 'no decision is a failure' 1 failure 'did not run' HOLD_LABELS="$hold"
fresh; held 'do-not-merge'; publish 'a hold that came after the decision wins' 1 failure "On hold: the label 'do-not-merge'" PASSED=true TEXT=settled HOLD_LABELS="$hold"
fresh; rm "$FAKE/pull.json"; publish 'labels that cannot be read again fail' 1 failure 'could be on hold' PASSED=true TEXT=settled HOLD_LABELS="$hold"
fresh; publish 'labels of no pull request fail' 1 failure 'could be on hold' PASSED=true TEXT=settled HOLD_LABELS="$hold" PR_NUMBER=
fresh; touch "$FAKE/deny-writes"; publish 'a status that cannot be published fails' 1 success '' PASSED=true TEXT=settled

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
