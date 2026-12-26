#!/usr/bin/env bash
# The merge gate's decision, from claude-review's result. Exit 0 pass, 1 fail.
# It fails closed: whatever cannot be read, or did not finish, is a failure.
#
# Environment: RESULT (JSON), REPO, PR_NUMBER, HEAD_SHA, SKIP_REASON,
# GITHUB_API_TOKEN, COMMENT_TOKEN, GITHUB_WORKFLOW_REF, and the optional
# HOLD_LABELS (one a line), CI_CHECK, FIX_WORKFLOW with DEFAULT_BRANCH, DECISION_LABEL, FOLLOW_UP_LABEL.
#
# A comment, label or dispatch that fails is a warning. None changes the decision.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
marker='<!-- merge-gate-sticky -->'

api() { GH_TOKEN="$GITHUB_API_TOKEN" gh "$@"; }
write() { GH_TOKEN="$COMMENT_TOKEN" gh "$@"; }
field() { jq -r "$1" <<<"$RESULT" 2>/dev/null || true; }

# The commit status's description. The last one written counts.
status_text() { echo "text=$(printf '%s' "$1" | tr -s '\r\n' '  ')" >> "${GITHUB_OUTPUT:-/dev/null}"; }
status_text 'Blocking review findings are open, or the review did not finish.'

sticky_id() {
  api api --paginate "repos/$REPO/issues/$PR_NUMBER/comments?per_page=100" 2>/dev/null \
    | jq -rs --arg m "$marker" 'add // [] | [.[] | select(.user.type == "Bot" and (.body // "" | startswith($m)))] | last | .id // empty' 2>/dev/null || true
}

fail() { # $1 Markdown: why
  local body id
  echo "::error::The review gate failed: $(head -n 1 <<<"$1")"
  body=$(printf '%s\n### ❌ Merge gate failed\n\n%s\n\n_The gate runs again on the next push._' "$marker" "$1")
  id=$(sticky_id)
  if [ -n "$id" ]; then
    write api -X PATCH "repos/$REPO/issues/comments/$id" -f body="$body" >/dev/null \
      || echo "::warning::Could not update the gate's comment."
  else
    write api -X POST "repos/$REPO/issues/$PR_NUMBER/comments" -f body="$body" >/dev/null \
      || echo "::warning::Could not post the gate's comment."
  fi
  exit 1
}

# The review and CI are separate required checks. Says so when CI is not green,
# so "passing" is not read as "ready to merge".
ci_note() {
  local state
  [ -n "${CI_CHECK:-}" ] || return 0
  state=$(api api -X GET "repos/$REPO/commits/$HEAD_SHA/check-runs" -f check_name="$CI_CHECK" -f filter=all -f per_page=100 2>/dev/null \
    | jq -r '[.check_runs[]?] | max_by(.id) | if . == null then "missing" elif .status != "completed" then "pending" else (.conclusion // "pending") end' 2>/dev/null) \
    || state=unknown
  case "${state:-unknown}" in
    success) ;;
    pending) echo "\`$CI_CHECK\` has not finished for this commit." ;;
    missing) echo "\`$CI_CHECK\` has not started for this commit." ;;
    unknown) echo "The state of \`$CI_CHECK\` could not be read." ;;
    *) echo "\`$CI_CHECK\` is red for this commit (\`$state\`)." ;;
  esac
}

# Fails when a hold label is on the pull request. It runs again before a pass rewrites
# the comment, and publish.sh reads the labels once more, for a label that comes later.
check_hold() {
  local held status=0
  held=$(GH_TOKEN="$GITHUB_API_TOKEN" "$here/hold.sh") || status=$?
  case "$status" in
    0)
      status_text "On hold: the label '$held' is on this pull request."
      fail "The label \`$held\` holds this pull request. Remove it, and the gate grades the review again."
      ;;
    1) ;;
    *) fail "This pull request's labels could not be read, so it could be on hold." ;;
  esac
}

# Turns a comment left by an earlier failure to passing. Never makes a new one.
pass() { # $1 Markdown
  local id note heading='### ✅ Merge gate passing'
  check_hold
  echo "The review gate passes: $(head -n 1 <<<"$1")"
  id=$(sticky_id)
  if [ -n "$id" ]; then
    note=$(ci_note)
    if [ -n "$note" ]; then
      heading='### ⚠️ Review findings are settled, but CI is not green'
      note=$'\n\n**CI:** '"$note"
    fi
    write api -X PATCH "repos/$REPO/issues/comments/$id" -f body="$(printf '%s\n%s\n\n%s%s' "$marker" "$heading" "$1" "$note")" >/dev/null \
      || echo "::warning::Could not update the gate's comment."
  fi
  exit 0
}

# A person's hold comes before everything else, a reason to skip included.
check_hold

if [ -n "${SKIP_REASON:-}" ]; then
  echo "Not graded: $SKIP_REASON"
  status_text "$SKIP_REASON"
  exit 0
fi

if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"${RESULT:-}"; then
  fail "The review job did not finish, so nothing cleared this commit. This is a fault in the job, not a finding about this pull request."
fi
if [ "$(field .head_sha)" != "$HEAD_SHA" ]; then
  fail "The review's result is for \`$(field .head_sha)\`, not for \`$HEAD_SHA\`."
fi

if [ "$(field .nothing_to_review)" = true ]; then
  text='No changed file is in the paths that this repo reviews.'
  status_text "$text"
  pass "$text"
fi

# Quotes Claude's own error text. It is one line, so it stays in the quote.
said() { [ -z "$1" ] || printf '\n\n**Claude said:**\n\n> %s' "$1"; }

if [ "$(field .gate_only)" != true ]; then
  outcome=$(field .review_outcome)
  if [ "$outcome" != success ]; then
    fail "The code review did not finish (\`${outcome:-unknown}\`), so nothing cleared this commit.$(said "$(field .review_error)")

This is a fault in the review job, not a finding about this pull request."
  fi

  # claude-code-action ends with success and no execution log when the pull
  # request's copy of the workflow differs from the default branch's: its guard
  # against a pull request that rewrites the workflow to reach the secrets. So
  # nobody reviewed the change. A run by hand uses the default branch's workflow,
  # and can review it.
  if [ "$(field .review_ran)" != true ]; then
    workflow=${GITHUB_WORKFLOW_REF%%@*}
    workflow=${workflow#"$REPO/"}
    if ! files=$(api api --paginate "repos/$REPO/pulls/$PR_NUMBER/files?per_page=100" --jq '.[].filename'); then
      fail "The review skipped itself, and this pull request's files could not be read to tell why."
    fi
    if grep -qxF -- "$workflow" <<<"$files"; then
      fail "The review skipped itself because this pull request edits \`$workflow\`. Run that workflow by hand from the default branch, with this pull request's number."
    fi
    fail "The review skipped itself because this branch's \`$workflow\` is behind the default branch. Merge the default branch into this one."
  fi
fi

status=0
GH_TOKEN="$GITHUB_API_TOKEN" "$here/../claude-review/find-summary.sh" >/dev/null || status=$?
case "$status" in
  0) ;;
  1) fail "The code review posted **no summary for \`$HEAD_SHA\`**. A review of an earlier commit says nothing about this one. Run the review again." ;;
  *) fail "This pull request's comments could not be read, so the review of \`$HEAD_SHA\` could not be confirmed." ;;
esac

outcome=$(field .gate_outcome)
if [ "$outcome" != success ]; then
  fail "The findings could not be classified (\`${outcome:-unknown}\`).$(said "$(field .gate_error)")

This is a fault in the review job, not a finding about this pull request."
fi
verdict=$(field '.verdict.verdict // empty')
case "$verdict" in
  pass | fail) ;;
  *) fail "The classification gave no verdict." ;;
esac
if [ "$(field '.verdict.outstanding_findings | type == "array" and all(.[]; type == "object")')" != true ]; then
  fail "The classification's list of open findings could not be read."
fi

number() { local n; n=$(field "$1"); [[ "$n" =~ ^[0-9]+$ ]] && echo "$n" || echo 0; }
docs=$(number '.verdict.docs_count // 0')
minor=$(number '.verdict.non_blocking_count // 0')
mechanical=$(number '[.verdict.outstanding_findings[]? | select(.fix_kind == "mechanical")] | length')
decision=$(number '[.verdict.outstanding_findings[]? | select(.fix_kind != "mechanical")] | length')
open=$((mechanical + decision))
findings=$(field '.verdict.outstanding_findings[]? | "- [\(.severity // "?")] [\(.fix_kind // "decision")] \(.title)"')
reason=$(field '.verdict.reason // ""')
echo "verdict=$verdict mechanical=$mechanical decision=$decision docs=$docs non_blocking=$minor"

# A pass that lists open findings contradicts itself.
if [ "$verdict" = pass ] && [ "$open" -gt 0 ]; then
  verdict=fail
  reason="The classification passed but still listed open Blocking findings. $reason"
fi

pull=$(api api "repos/$REPO/pulls/$PR_NUMBER" --jq '[.state, (.merged_at != null), (.head.repo.full_name // "none"), .head.sha] | @tsv' 2>/dev/null || true)
IFS=$'\t' read -r state merged from head <<<"$pull"

label() { # $1 a label
  write api -X POST "repos/$REPO/issues/$PR_NUMBER/labels" -f "labels[]=$1" >/dev/null \
    || { echo "::warning::Could not add the label '$1'."; return 1; }
}

note=''
if [ -n "${FIX_WORKFLOW:-}" ] && [ $((docs + mechanical)) -gt 0 ] && [ "$state" = open ] \
  && [ "$from" = "$REPO" ] && [ "$head" = "$HEAD_SHA" ]; then
  if api api -X POST "repos/$REPO/actions/workflows/$FIX_WORKFLOW/dispatches" -f ref="${DEFAULT_BRANCH:-main}" \
    -f "inputs[pr_number]=$PR_NUMBER" -f "inputs[head_sha]=$HEAD_SHA" >/dev/null; then
    note=$'\n\n'"An agent is applying the review's fixes ($docs docs and comments, $mechanical mechanical) to this branch. Its push starts a new review."
  else
    echo "::warning::Could not start $FIX_WORKFLOW."
  fi
fi
if [ -n "${DECISION_LABEL:-}" ] && [ "$decision" -gt 0 ] && [ "$state" = open ]; then
  label "$DECISION_LABEL" || true
fi
# A merged pull request can take no more fixes, so file what is still open.
if [ -n "${FOLLOW_UP_LABEL:-}" ] && [ "$merged" = true ] && [ $((open + docs + minor)) -gt 0 ]; then
  if label "$FOLLOW_UP_LABEL"; then
    note+=$'\n\n'"This pull request was already merged, so its open findings are being filed as issues."
  fi
fi

if [ "$verdict" = pass ]; then
  status_text 'Blocking review findings are settled.'
  pass "Every Blocking review finding is fixed here or tracked in a \`pr-feedback\` issue.$note"
fi

how='Push a fix.'
[ -z "${FOLLOW_UP_LABEL:-}" ] || how="Push a fix, or add the \`$FOLLOW_UP_LABEL\` label to file them as issues."
fail "Blocking review findings are open. $how$note

**Why:** ${reason:-_no reason given_}

**Open findings**
${findings:-_none listed_}"
