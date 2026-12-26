#!/usr/bin/env bash
# Runs each real linter on one good and one bad file, with and without the repo's
# own config, and checks result.sh. Downloads the pinned releases.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export RUNNER_TEMP="$tmp/runner" LINT_DIR="$tmp/lists"
repo="$tmp/repo"
mkdir -p "$RUNNER_TEMP" "$LINT_DIR" "$repo/.github/workflows" "$repo/d (x)"
cd "$repo"
git init -q

# shellcheck disable=SC2016 # The bad script is text.
{
  printf '#!/bin/sh\necho "$1"\n' > good.sh
  printf '#!/bin/sh\necho $1\n' > 'd (x)/bad.sh'
  printf 'on: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo "$HOME"\n' > .github/workflows/good.yml
  printf 'on: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo $HOME\n' > .github/workflows/bad.yml
}
cat > .github/workflows/app.yml <<'Y'
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/create-github-app-token@v3
        with: {client-id: "1", private-key: "2"}
Y
printf 'FROM alpine:3.22\nCMD ["true"]\n' > Dockerfile
printf 'FROM alpine\nCMD ["true"]\n' > bad.Dockerfile
printf 'on: {a: 1}\n' > good.yml
printf 'a:   1\n' > bad.yml

fail=0
# check NAME WANT LINTER FILE [ARGS]: WANT is 0 for a clean run and 1 for findings.
check() {
  local got=0
  printf '%s\0' "$4" > "$LINT_DIR/$3.files"
  ARGS="${5:-}" "$here/run-linter.sh" "$3" > "$tmp/$3.out" 2>&1 || got=1
  if [ "$got" != "$2" ]; then
    echo "FAIL: $1: exit $got, want $2"
    cat "$tmp/$3.out"
    fail=1
  fi
}
has() { grep -qF "$2" "$tmp/$1.out" || { echo "FAIL: $1 did not say $2"; cat "$tmp/$1.out"; fail=1; }; }

check 'shellcheck, good' 0 shellcheck good.sh
check 'shellcheck, bad, and a path with spaces' 1 shellcheck 'd (x)/bad.sh'
has shellcheck SC2086
check 'args reach the linter' 0 shellcheck 'd (x)/bad.sh' $'--exclude=SC2086\n--severity=style'
echo 'disable=SC2086' > .shellcheckrc
check "the repo's .shellcheckrc counts" 0 shellcheck 'd (x)/bad.sh'

check 'actionlint, good' 0 actionlint .github/workflows/good.yml
check 'actionlint runs shellcheck' 1 actionlint .github/workflows/bad.yml
has actionlint SC2086

check "actionlint, a newer action than it knows" 0 actionlint .github/workflows/app.yml

check 'hadolint, good' 0 hadolint Dockerfile
check 'hadolint, bad' 1 hadolint bad.Dockerfile
has hadolint DL3006
echo 'ignored: [DL3006]' > .hadolint.yaml
check "the repo's .hadolint.yaml counts" 0 hadolint bad.Dockerfile

check "yamllint, good by the kit's rules" 0 yamllint good.yml
check 'yamllint, bad' 1 yamllint bad.yml
check 'a config in args replaces the kit rules' 0 yamllint bad.yml '-d relaxed'
printf 'rules:\n  colons: disable\n' > .yamllint
check "the repo's .yamllint counts" 0 yamllint bad.yml

# More files than one batch holds. check_many NAME WANT LINTER FILE...
check_many() {
  local name="$1" want="$2" linter="$3" got=0
  shift 3
  printf '%s\0' "$@" > "$LINT_DIR/$linter.files"
  ARGS='' "$here/run-linter.sh" "$linter" > "$tmp/$linter.out" 2>&1 || got=1
  if [ "$got" != "$want" ]; then
    echo "FAIL: $name: exit $got, want $want"
    cat "$tmp/$linter.out"
    fail=1
  fi
}
rm .shellcheckrc .yamllint
mkdir many
for i in $(seq 100 219); do
  cp good.sh "many/$i.sh"
  cp good.yml "many/$i.yml"
done
check_many 'shellcheck, 120 good files' 0 shellcheck many/*.sh
check_many 'yamllint, 120 good files' 0 yamllint many/*.yml
rm .hadolint.yaml
for i in $(seq 100 119); do cp Dockerfile "many/$i.Dockerfile"; done
check_many 'hadolint, 20 good files' 0 hadolint many/*.Dockerfile
cp bad.Dockerfile many/101.Dockerfile
check_many 'hadolint, one bad file in an early batch' 1 hadolint many/*.Dockerfile
has hadolint many/101.Dockerfile
cp 'd (x)/bad.sh' many/120.sh
cp bad.yml many/120.yml
check_many 'shellcheck, one bad file in an early batch' 1 shellcheck many/*.sh
has shellcheck many/120.sh
check_many 'yamllint, one bad file in an early batch' 1 yamllint many/*.yml
has yamllint many/120.yml
cp good.sh many/120.sh
# 100.sh takes a variable from 219.sh, which is in another batch.
# shellcheck disable=SC2016 # The script is text.
printf '#!/bin/sh\n. ./many/219.sh\necho "$from_219"\n' > many/100.sh
printf '#!/bin/sh\nfrom_219=1\nexport from_219\n' > many/219.sh
check_many 'shellcheck, a sourced file in another batch' 0 shellcheck many/*.sh

printf '' > "$LINT_DIR/shellcheck.files"
"$here/run-linter.sh" shellcheck > /dev/null || { echo 'FAIL: no files must pass'; fail=1; }

result() { RESULTS="$1" "$here/result.sh" > /dev/null 2>&1; }
result $'a success\nb skipped' || { echo 'FAIL: success and skipped must pass'; fail=1; }
for r in $'a success\nb failure' 'a cancelled' 'a '; do
  if result "$r"; then echo "FAIL: '$r' must fail"; fail=1; fi
done
exit "$fail"
