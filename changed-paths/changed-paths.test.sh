#!/usr/bin/env bash
# Tests for changed-paths.sh against throwaway git repos. It must print the
# change's paths for a PR merge commit and a merge-queue commit, and must fail
# (so the caller runs every lane) whenever it cannot read a diff.
set -euo pipefail
script="$(cd "$(dirname "$0")" && pwd)/changed-paths.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail=0
check() { [[ "$2" == "$3" ]] || { echo "FAIL: $1 -> '$3', want '$2'"; fail=1; }; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
g() { git -C "$tmp/work" "$@" >/dev/null 2>&1; }

git init -q -b main "$tmp/origin.git" --bare
git clone -q "$tmp/origin.git" "$tmp/work" 2>/dev/null
mkdir -p "$tmp/work/backend" "$tmp/work/docs"
echo a >"$tmp/work/backend/a.py"; echo o >"$tmp/work/backend/old.py"; echo r >"$tmp/work/README.md"
g add -A; g commit -m base; g push -q origin main
base=$(git -C "$tmp/work" rev-parse HEAD)

# The PR branch: one edit and one rename out of backend/.
g checkout -b pr
echo b >>"$tmp/work/backend/a.py"
g commit -am edit
g mv backend/old.py docs/old.md; g commit -m move
# main moves on, so the merge commit's first parent is not the PR's base.
g checkout main; echo r2 >>"$tmp/work/README.md"; g commit -am main-moves
g merge --no-ff -m merge pr

run() { # event, queue base
  local status=0
  (cd "$tmp/work" && EVENT_NAME="$1" QUEUE_BASE="${2:-}" "$script") >"$tmp/out" 2>/dev/null || status=$?
  printf '%s:%s' "$status" "$(LC_ALL=C sort "$tmp/out" | paste -sd' ')"
}

check 'pull_request lists the PR paths, the old name of a rename too' \
  '0:backend/a.py backend/old.py docs/old.md' "$(run pull_request)"

g push -q origin main
check 'merge_group diffs against the queue base' \
  '0:README.md backend/a.py backend/old.py docs/old.md' "$(run merge_group "$base")"
check 'merge_group with no base fails' '1:' "$(run merge_group '')"

check 'push fails, so the caller runs every lane' '1:' "$(run push)"
check 'no event fails' '1:' "$(run '')"

# A plain non-ASCII name is printed as is, so it selects its lane.
g checkout -q -b names main
touch "$tmp/work/backend/café.py"; g add -A; g commit -m accent
g checkout -q main; g merge --no-ff -m merge-names names
check 'a non-ASCII name is printed unquoted' '0:backend/café.py' "$(run pull_request)"

# A name git must quote fails, so every lane runs.
g checkout -q -b quoted main
printf x >"$tmp/work/backend/a\"b.py"; g add -A; g commit -m quote
g checkout -q main; g merge --no-ff -m merge-quoted quoted
check 'a name git quotes fails, so every lane runs' '1:' "$(run pull_request)"

g checkout -q --detach "$base"
check 'pull_request on a commit that is not a merge fails' '1:' "$(run pull_request)"

exit "$fail"
