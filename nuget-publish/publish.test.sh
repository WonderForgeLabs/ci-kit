#!/usr/bin/env bash
# Tests publish.sh with a fake `dotnet` that logs its calls and makes the packages.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/dotnet" <<'DOTNET'
#!/usr/bin/env bash
# The output directory is new each time, so it is logged as OUT.
if [ "$1" = pack ]; then
  out="$6"
  [ -n "${NO_PACKAGE:-}" ] || touch "$out/$(basename "$2").nupkg"
  echo "${*/$out/OUT}" >> "$LOG"
else
  echo "${*/$3/$(basename "$3")}" >> "$LOG"
fi
DOTNET
chmod +x "$tmp/bin/dotnet"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" RUNNER_TEMP="$tmp"
fail=0
# check NAME WANT_STATUS WANT_LOG [VAR=value...]: the whole log, or '' for no call at all.
check() {
  local name="$1" want="$2" text="$3" got=0
  shift 3
  : > "$LOG"
  env -u GITHUB_REF_TYPE -u GITHUB_REF_NAME GITHUB_REPOSITORY_OWNER=me SOURCE=https://s PROJECTS=src/A TOKEN=k JOB_TOKEN=j "$@" "$here/publish.sh" > "$tmp/out" 2>&1 || got=$?
  if [ "$got" != "$want" ] || [ "$(cat "$LOG")" != "$text" ]; then
    echo "FAIL: $name: exit $got, want $want with:"; echo "$text"; echo '--- got'; cat "$LOG" "$tmp/out"; fail=1
  fi
}
pack='pack src/A --configuration Release --output OUT'
push='nuget push A.nupkg --source https://s --skip-duplicate --api-key k'
check 'the project has the version' 0 "$pack"$'\n'"$push"
check 'a tag sets it' 0 "$pack -p:Version=2.1.0"$'\n'"$push" GITHUB_REF_TYPE=tag GITHUB_REF_NAME=v2.1.0
check 'the input comes first' 0 "$pack -p:Version=3.0.0"$'\n'"$push" VERSION=3.0.0 GITHUB_REF_TYPE=tag GITHUB_REF_NAME=v2.1.0
check 'a branch does not' 0 "$pack"$'\n'"$push" GITHUB_REF_TYPE=branch GITHUB_REF_NAME=v9
check 'nor a tag that is no version' 0 "$pack"$'\n'"$push" GITHUB_REF_TYPE=tag GITHUB_REF_NAME=docs-2026
check 'projects are trimmed, and blank lines skipped' 0 \
  "$pack"$'\npack src/B C --configuration Release --output OUT\n'"$push"$'\nnuget push B C.nupkg --source https://s --skip-duplicate --api-key k' \
  PROJECTS=$'\n  src/A  \n\n\tsrc/B C\n'
check 'args' 0 "$pack --no-restore -v q"$'\n'"$push --timeout 9" PACK_ARGS=$'--no-restore\n-v q' PUSH_ARGS='--timeout 9'
check "no key: the job's token does not go to another source" 0 "$pack"$'\n'"${push% --api-key k}" TOKEN=
check "the job's token goes to GitHub Packages" 0 \
  "$pack"$'\nnuget push A.nupkg --source https://nuget.pkg.github.com/me/index.json --skip-duplicate --api-key j' TOKEN='' SOURCE=''
check 'a project that makes no package fails, and nothing is pushed' 1 "$pack" NO_PACKAGE=1
check 'only blank projects fail' 1 '' PROJECTS=$' \n '
check 'also when it is named' 0 \
  "$pack"$'\nnuget push A.nupkg --source https://nuget.pkg.github.com/Me/index.json --skip-duplicate --api-key j' TOKEN='' SOURCE=https://nuget.pkg.github.com/Me/index.json
check "but not to another owner's" 0 \
  "$pack"$'\nnuget push A.nupkg --source https://nuget.pkg.github.com/you/index.json --skip-duplicate' TOKEN='' SOURCE=https://nuget.pkg.github.com/you/index.json
exit "$fail"
