#!/usr/bin/env bash
# Decides whether ACTOR may start the bot, and writes `allowed=true|false` to
# $GITHUB_OUTPUT: a person with write access, or one that ALLOWED_BOTS or
# ALLOWED_NON_WRITE_USERS names.
#
# claude-code-action decides it again, and fails the job for anybody else. In a public
# repo each stranger who writes the trigger phrase would then leave a red run.
set -euo pipefail
: "${REPO:?}" "${ACTOR:?}"

answer() { echo "$2"; echo "allowed=$1" >> "$GITHUB_OUTPUT"; exit 0; }
# named LIST: whether it holds ACTOR, in any case, with or without `[bot]`.
named() {
  local name list="${1,,}" actor="${ACTOR,,}"
  while read -r name; do
    if [ -n "$name" ] && [ "${name%'[bot]'}" = "${actor%'[bot]'}" ]; then return 0; fi
  done <<<"${list//,/$'\n'}"
  return 1
}
bots="${ALLOWED_BOTS:-}" users="${ALLOWED_NON_WRITE_USERS:-}"
if named "$bots" || named "$users" || [ "${users// /}" = '*' ]; then answer true "$ACTOR may ask: the config names them."; fi
if [[ "$ACTOR" == *'[bot]' ]]; then
  [ "${bots// /}" != '*' ] || answer true "$ACTOR may ask: every bot may."
  answer false "::notice::Not answered: allowed_bots does not name $ACTOR."
fi

# Some apps act under a name that is no account, such as Copilot: that is a 404.
error=$(mktemp "${RUNNER_TEMP:-/tmp}/ci-kit-ask-XXXX")
permission=$(gh api "repos/$REPO/collaborators/$ACTOR/permission" --jq .permission 2>"$error") || {
  if grep -q 'HTTP 404' "$error"; then answer false "::notice::Not answered: $ACTOR has no write access."; fi
  echo "::error::Could not read what $ACTOR may do in $REPO: $(tr '\n' ' ' <"$error")"
  exit 1
}
case "$permission" in
  admin | maintain | write) answer true "$ACTOR may ask: they have $permission access." ;;
  *) answer false "::notice::Not answered: $ACTOR has no write access." ;;
esac
