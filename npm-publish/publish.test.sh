#!/usr/bin/env bash
# Tests publish.sh with a fake `npm` that logs its calls and answers `npm view`.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/npm" <<'NPM'
#!/usr/bin/env bash
echo "$*" >> "$LOG"
echo "$1 token=${NODE_AUTH_TOKEN:-} job=${JOB_TOKEN:-}" >> "$LOG"
case "$1" in
  view) echo "$VIEW"; echo "${VIEW_ERR:-}" >&2; exit "$VIEW_STATUS" ;;
  version) jq --arg v "${*: -1}" '.version = $v' package.json > p && mv p package.json ;;
esac
NPM
chmod +x "$tmp/bin/npm"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log"
fail=0
# check NAME WANT_STATUS WANT_IN_LOG [VAR=value...]: '' for no publish at all.
check() {
  local name="$1" want="$2" text="$3" got=0
  shift 3
  rm -rf "$tmp/pkg"; mkdir "$tmp/pkg"; : > "$LOG"
  echo '{"name":"@o/p","version":"1.0.0"}' > "$tmp/pkg/package.json"
  touch "$tmp/pkg/package-lock.json"
  (cd "$tmp/pkg" && env -u GITHUB_REF_TYPE -u GITHUB_REF_NAME REGISTRY=https://r VIEW='' VIEW_ERR='npm error code E404' VIEW_STATUS=1 "$@" "$here/publish.sh") > "$tmp/out" 2>&1 || got=$?
  if [ "$got" != "$want" ] || { [ -n "$text" ] && ! grep -qxF -- "$text" "$LOG"; } || { [ -z "$text" ] && grep -q '^publish' "$LOG"; }; then
    echo "FAIL: $name: exit $got, want $want with '$text'"; cat "$LOG" "$tmp/out"; fail=1
  fi
}
check 'a new version is published' 0 'publish --registry https://r'
check 'with the version of package.json' 0 'view @o/p@1.0.0 version --registry https://r --json'
check 'a tag sets the version' 0 'view @o/p@2.1.0 version --registry https://r --json' GITHUB_REF_TYPE=tag GITHUB_REF_NAME=v2.1.0
check 'a branch does not' 0 'view @o/p@1.0.0 version --registry https://r --json' GITHUB_REF_TYPE=branch GITHUB_REF_NAME=v9
check 'the input comes first' 0 'view @o/p@3.0.0 version --registry https://r --json' VERSION=3.0.0 GITHUB_REF_TYPE=tag GITHUB_REF_NAME=v2.1.0
check 'a version that is there is left alone' 0 '' VIEW='"1.0.0"' VIEW_STATUS=0
check 'a registry that cannot be read fails' 1 '' VIEW_ERR='npm error code E401' VIEW_STATUS=1
check 'a new version of a known package, with a warning' 0 'publish --registry https://r' VIEW_ERR='npm warn Unknown project config' VIEW_STATUS=0
check 'an answer for another version is no match' 0 'publish --registry https://r' VIEW='"0.9.0"' VIEW_STATUS=0
check 'a tag that is no version' 0 'view @o/p@1.0.0 version --registry https://r --json' GITHUB_REF_TYPE=tag GITHUB_REF_NAME=docs-2026
check 'a prerelease gets a tag' 0 'publish --registry https://r --tag next' VERSION=2.0.0-rc.1
check 'and keeps its own' 0 'publish --registry https://r --tag beta' VERSION=2.0.0-rc.1 PUBLISH_ARGS='--tag beta'
check 'its token goes to the registry' 0 'publish token=t job=' TOKEN=t JOB_TOKEN=j
check "the job's token does not go to another registry" 0 'publish token= job=' JOB_TOKEN=j
check 'nor to one that only looks like it' 0 'publish token= job=' JOB_TOKEN=j REGISTRY=https://npm.pkg.github.com.evil.example
check "the job's token goes to GitHub Packages" 0 'publish token=j job=' JOB_TOKEN=j REGISTRY=https://npm.pkg.github.com
check 'args' 0 'publish --registry https://r --tag next --dry-run' PUBLISH_ARGS=$'--tag next\n--dry-run'
check 'args for the install' 0 'ci --ignore-scripts' INSTALL_ARGS=--ignore-scripts
exit "$fail"
