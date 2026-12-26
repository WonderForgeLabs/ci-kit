#!/usr/bin/env bash
# Runs open-linter-update.sh in clones of a scratch repo, with a fake gh.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/open-linter-update.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failed=0
export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name person
git config --global user.email person@example.com
git config --global init.defaultBranch main
git config --global advice.detachedHead false

# Runs the filter of `gh pr list` on the JSON in $OPEN or $CLOSED, and logs what would
# change something.
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  "pr list"*"--state open"*) jq -r "${@: -1}" <<<"${OPEN:-[]}" ;;
  "pr list"*"--state closed"*) jq -r "${@: -1}" <<<"${CLOSED:-[]}" ;;
  *) all="$*"; echo "${all%% --body-file*}" >>"$LOG"; cp "${@: -1}" "$LOG.body" ;;
esac
EOF
chmod +x "$tmp/bin/gh"
export LOG="$tmp/log"

git init -q --bare "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/seed" 2>/dev/null
(cd "$tmp/seed" && echo 1 >tools.txt && git add . && git commit -qm one && git push -q origin main 2>/dev/null)

# go VERSION [CHANGES]: one weekly run that finds VERSION. Leaves $out, $rc and $LOG.
go() {
  rm -rf "$tmp/work" "$LOG" "$LOG.body"
  git clone -q "$tmp/origin.git" "$tmp/work"
  echo "$1" >"$tmp/work/tools.txt"
  out=$(cd "$tmp/work" && CHANGES="${2:-lint 1 to $1}" PATH="$tmp/bin:$PATH" "$script" 2>&1)
  rc=$?
}
head_of() { git -C "$tmp/origin.git" rev-parse -q --verify "refs/heads/$1"; }
check() { # name, command...
  local name="$1"
  shift
  if "$@"; then echo "ok   $name"; else echo "FAIL $name (rc $rc): $out"; failed=1; fi
}
# shellcheck disable=SC2329 # `check` calls it.
logged() { [ "$rc" = 0 ] && [ "$(cat "$LOG" 2>/dev/null)" = "$1" ]; }

git -C "$tmp/seed" push -q origin main:x/deps/linters 2>/dev/null
go 2
check 'a first update opens a pull request' logged 'pr create --head deps/linters --title deps: Update lint 1 to 2'
first=$(head_of deps/linters)
ours='[{"number": 9, "isCrossRepository": true}, {"number": 7, "isCrossRepository": false}]'
OPEN=$ours GIT_COMMITTER_DATE='2030-01-01T00:00:00Z' go 2
check 'the same update changes no commit' [ "$(head_of deps/linters)" = "$first" ]
OPEN=$ours go 3
check 'a newer one refreshes the pull request' logged 'pr edit 7 --title deps: Update lint 1 to 3'
check 'and its branch' [ "$(head_of deps/linters)" != "$first" ]

# closed MERGED_AT FROM_A_FORK: a closed pull request with version 4.
closed() { printf '[{"title": "deps: Update lint 1 to 4", "mergedAt": %s, "isCrossRepository": %s}]' "$1" "$2"; }
CLOSED=$(closed null false) go 4
check 'an update that a person closed stays closed' logged ''
CLOSED=$(closed null false) go 5
check 'the one after it does not' logged 'pr create --head deps/linters --title deps: Update lint 1 to 5'
CLOSED=$(closed null true) go 4
check 'a closed one of a fork does not count' logged 'pr create --head deps/linters --title deps: Update lint 1 to 4'
CLOSED=$(closed '"2030-01-01T00:00:00Z"' false) go 4
check 'a merged one does not either' logged 'pr create --head deps/linters --title deps: Update lint 1 to 4'

go 6 $'actionlint 1 to 2\nlint 1 to 6'
check 'the title names each linter' logged 'pr create --head deps/linters --title deps: Update actionlint 1 to 2, lint 1 to 6'
check 'an actionlint update names the lines to remove' grep -q 'run-linter.sh' "$LOG.body"
go 7
check 'another one does not' [ "$(grep -c 'run-linter.sh' "$LOG.body")" = 0 ]

(cd "$tmp/seed" && git fetch -q origin deps/linters && git switch -q --detach FETCH_HEAD \
  && echo mine >mine && git add . && git commit -qm mine && git push -q origin HEAD:deps/linters)
mine=$(head_of deps/linters)
go 8
check "a person's commit stays" [ "$(head_of deps/linters)" = "$mine" ]
check 'and nothing else changes' logged ''

mv "$tmp/origin.git" "$tmp/gone.git"
out=$(cd "$tmp/work" && git switch -q main && echo 9 >tools.txt && CHANGES='lint 1 to 9' PATH="$tmp/bin:$PATH" "$script" 2>&1)
rc=$?
check 'a branch that cannot be read is an error' [ "$rc" != 0 ]
exit "$failed"
