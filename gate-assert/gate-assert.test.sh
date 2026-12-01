#!/usr/bin/env bash
# Tests for gate-assert.sh. Every path that should fail closed is proved here.
set -euo pipefail
script="$(cd "$(dirname "$0")" && pwd)/gate-assert.sh"
fail=0
run() { local status=0; printf '%s' "$1" | "$script" >/dev/null 2>&1 || status=$?; echo "$status"; }
check() { [[ "$2" == "$3" ]] || { echo "FAIL: $1 -> exit $3, want $2"; fail=1; }; }

check 'success passes'                        0 "$(run $'true success Build\n')"
check 'a skip that was not required passes'   0 "$(run $'false skipped Web tests\n')"
check 'a mix passes'                          0 "$(run $'true success Build\nfalse skipped Web\n')"
check 'comments and blank lines are ignored'  0 "$(run $'# c\n\ntrue success Build\n')"
check 'a last line with no newline is read'   1 "$(run $'true success Build\ntrue failure Test')"

check 'a skip that was required fails'        1 "$(run $'true skipped .NET tests\n')"
check 'failure fails'                         1 "$(run $'false failure Web\n')"
check 'cancelled fails'                       1 "$(run $'false cancelled Web\n')"
check 'an empty result fails as malformed'    2 "$(run $'true  Build\n')"
check 'one failure among passes fails'        1 "$(run $'true success A\ntrue failure B\ntrue success C\n')"

check 'an empty required is malformed'        2 "$(run $' skipped Web\n')"
check 'a required that is not a boolean'      2 "$(run $'yes skipped Web\n')"
check 'a missing label is malformed'          2 "$(run $'true success\n')"
check 'no checks at all fails'                2 "$(run '')"
check 'only comments is no checks'            2 "$(run $'# nothing\n')"

out=$(printf 'true success Build and test\n' | "$script")
[[ "$out" == *"ok       Build and test"* ]] || { echo "FAIL: label with spaces not printed: $out"; fail=1; }

exit "$fail"
