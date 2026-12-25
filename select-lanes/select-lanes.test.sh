#!/usr/bin/env bash
# shellcheck disable=SC2016 # ${name} in single quotes is config text, not an expansion.
# Tests for select-lanes.sh. Both directions matter: a lane's change must select
# it, and an unrelated one must not. A config error must fail, never select nothing.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
script="$here/select-lanes.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail=0

# --- ScadBuddy's own table, run against its lanes in config form -------------
cases=0
while IFS= read -r line; do
  [[ "$line" =~ ^(#.*)?$ ]] && continue
  want="${line%% | *}"
  read -ra paths <<<"${line#* | }"
  got=$(printf '%s\n' "${paths[@]}" | "$script" --config "$here/testdata/scadbuddy.conf" | cut -d= -f2 | paste -sd' ')
  [[ "$got" == "$want" ]] || { echo "FAIL: ${paths[*]} -> $got, want $want"; fail=1; }
  cases=$((cases + 1))
done <"$here/testdata/scadbuddy.cases"
[ "$cases" -eq 86 ] || { echo "FAIL: read only $cases ScadBuddy cases"; fail=1; }

got=$(printf '' | "$script" --config "$here/testdata/scadbuddy.conf" | paste -sd' ')
[[ "$got" == "backend=false agent_durable=false rust=false image=false android=false frontend=false agent=false docs_only=false" ]] \
  || { echo "FAIL: empty -> $got"; fail=1; }
got=$("$script" --config "$here/testdata/scadbuddy.conf" all | paste -sd' ')
[[ "$got" == "backend=true agent_durable=true rust=true image=true android=true frontend=true agent=true docs_only=false" ]] \
  || { echo "FAIL: all -> $got"; fail=1; }

# --- config handling ----------------------------------------------------------
# run <config text> <stdin paths...>: prints "<exit>:<output on one line>".
run() {
  local conf="$1"; shift
  printf '%s\n' "$conf" >"$tmp/c.conf"
  local status=0
  printf '%s\n' "$@" | "$script" --config "$tmp/c.conf" >"$tmp/out" 2>/dev/null || status=$?
  printf '%s:%s' "$status" "$(paste -sd' ' "$tmp/out")"
}
check() { [[ "$2" == "$3" ]] || { echo "FAIL: $1 -> $3, want $2"; fail=1; }; }

check 'no docs rule: a Markdown file is code' '0:web=false docs_only=false' \
  "$(run 'lane web = ^web/' README.md)"
check 'no docs rule: a lane path selects' '0:web=true docs_only=false' \
  "$(run 'lane web = ^web/' web/a.ts)"
check 'comments, blank lines and spacing are ignored' '0:web=true docs_only=false' \
  "$(run $'# c\n\n   lane   web   =   ^web/   ' web/a.ts)"
check 'a def is not printed' '0:web=true docs_only=false' \
  "$(run $'def w = ^web/\nlane web = ${w}' web/a.ts)"
check 'a lane can use an earlier lane' '0:api=false web=true docs_only=false' \
  "$(run $'lane api = ^api/\nlane web = (${api})|(^web/)' web/a.ts)"
check 'and is true when the earlier lane is' '0:api=true web=true docs_only=false' \
  "$(run $'lane api = ^api/\nlane web = (${api})|(^web/)' api/a.cs)"
check 'docs only' '0:web=false docs_only=true' \
  "$(run $'lane web = ^web/\ndocs = \\.md$' web/README.md)"
check 'keep overrides docs' '0:web=true docs_only=false' \
  "$(run $'lane web = ^web/\ndocs = \\.md$\nkeep = ^web/spec\\.md$' web/spec.md)"
check 'the config path comes from CI_LANES_CONFIG' 'web=true docs_only=false' \
  "$(printf 'lane web = ^web/\n' >"$tmp/env.conf"; echo web/a | CI_LANES_CONFIG="$tmp/env.conf" "$script" | paste -sd' ')"

# Each config error exits 2 and prints no lanes.
check 'an unknown ${name} fails' '2:' "$(run 'lane web = ${nope}' web/a)"
check 'a ${name} defined later fails' '2:' "$(run $'lane web = ${w}\ndef w = ^web/' web/a)"
check 'a duplicate name fails' '2:' "$(run $'lane web = ^web/\nlane web = ^www/' web/a)"
check 'a def and a lane cannot share a name' '2:' "$(run $'def web = ^w/\nlane web = ^web/' web/a)"
check 'docs_only is reserved' '2:' "$(run 'lane docs_only = ^x/' x/a)"
check 'an unparsable line fails' '2:' "$(run $'lane web = ^web/\nweb: ^web/' web/a)"
check 'an empty value fails' '2:' "$(run 'lane web =' web/a)"
check 'a config with no lane fails' '2:' "$(run 'def w = ^web/' web/a)"
check 'a missing config fails' '2:' \
  "$(set +e; echo web/a | "$script" --config "$tmp/missing.conf" >/dev/null 2>&1; echo "$?:")"
check 'an unknown argument fails' '2:' \
  "$(set +e; "$script" --config "$here/testdata/scadbuddy.conf" bogus </dev/null >/dev/null 2>&1; echo "$?:")"

exit "$fail"
