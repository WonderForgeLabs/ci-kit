#!/usr/bin/env bash
# Installs one linter at the kit's version and runs it on the planned files.
#
#   run-linter.sh actionlint|shellcheck|yamllint|hadolint
#
# LINT_DIR holds <linter>.files, a NUL-separated list. ARGS holds more flags for the
# linter, split on white space. The linter finds the repo's own config file itself.
set -euo pipefail

linter="${1:?usage: run-linter.sh actionlint|shellcheck|yamllint|hadolint}"
here="$(cd "$(dirname "$0")" && pwd)"
bin="${RUNNER_TEMP:?}/ci-kit-lint-tools"
files="${LINT_DIR:?}/$linter.files"
mkdir -p "$bin"

# download TOOL: puts TOOL in $bin, after checking its SHA-256.
download() {
  local tool="$1" sum url file
  [ ! -x "$bin/$tool" ] || return 0
  read -r _ _ sum url < <(awk -v t="$tool" -v m="$(uname -m)" '$1 == t && $2 == m' "$here/tools.txt") \
    || { echo "::error::ci-kit has no $tool for $(uname -s) $(uname -m)"; exit 1; }
  file="$bin/$tool.download"
  curl -fsSL --retry 5 --retry-all-errors --connect-timeout 20 --max-time 300 -o "$file" "$url" \
    || { echo "::error::Could not download $url"; exit 1; }
  echo "$sum  $file" | sha256sum -c --quiet - || { echo "::error::$url does not have the expected SHA-256"; exit 1; }
  case "$url" in
    *.tar.gz)
      local dir="$bin/$tool.unpacked"
      mkdir -p "$dir"
      tar -xzf "$file" -C "$dir"
      mv "$(find "$dir" -type f -name "$tool")" "$bin/$tool"
      ;;
    *) mv "$file" "$bin/$tool" ;;
  esac
  chmod +x "$bin/$tool"
}

args=()
read -ra args <<<"$(tr '\n' ' ' <<<"${ARGS:-}")"
case "$linter" in
  shellcheck | hadolint) download "$linter" ;;
  actionlint)
    download actionlint
    # actionlint runs the shellcheck that it finds on PATH on each `run:`.
    download shellcheck
    # actionlint 1.7.12 has the inputs of an older v3 of this action, which knows no
    # `client-id`. Remove this when tools.txt has a version that does.
    args+=(-ignore 'missing input "app-id" which is required by action "actions/create-github-app-token@v3"')
    args+=(-ignore 'input "client-id" is not defined in action "actions/create-github-app-token@v3"')
    ;;
  yamllint)
    # --target, so that nothing else on the runner changes.
    python3 -I -m pip install --quiet --disable-pip-version-check --no-deps --require-hashes \
      --target "$bin/python" --upgrade -r "$here/requirements.txt" \
      || { echo "::error::Could not install yamllint. It needs python3 with pip"; exit 1; }
    export PYTHONPATH="$bin/python"
    own=false
    for f in .yamllint .yamllint.yaml .yamllint.yml; do [ ! -f "$f" ] || own=true; done
    # A config that is named in `args` counts as the repo's own too.
    [[ ! " ${args[*]} " =~ \ (-c|-d|--config-(file|data)) ]] || own=true
    [ "$own" = true ] || args=(-c "$here/defaults/yamllint.yml" "${args[@]}")
    ;;
  *) echo "::error::unknown linter $linter"; exit 2 ;;
esac

export PATH="$bin:$PATH"
run=("$linter")
# Not `python3 -m`: without -I, that looks for modules in the repo first.
[ "$linter" != yamllint ] || run=("$bin/python/bin/yamllint")
echo "$linter ${args[*]} on $(tr -cd '\0' <"$files" | wc -c) files"
if [ "$linter" = actionlint ]; then
  # It works on its files in parallel itself.
  xargs -0 -r "${run[@]}" "${args[@]}" <"$files"
  exit
fi
# Batches side by side, 4 at most: a container's CPU and memory limits don't show in
# nproc. shellcheck follows a `source` only into a file that is in the same batch, so
# -x lets it follow any. xargs fails when a batch does. Each batch writes to a file of
# its own, so the findings of two batches never mix.
[ "$linter" != shellcheck ] || args=(-x "${args[@]}")
jobs=$(nproc)
[ "$jobs" -le 4 ] || jobs=4
# yamllint starts slowly and reads a file fast.
[ "$linter" = yamllint ] && batch=50 || batch=8
found=$(mktemp -d "$RUNNER_TEMP/$linter.XXXXXX")
code=0
# shellcheck disable=SC2016 # The batch's own shell expands these.
xargs -0 -r -P "$jobs" -n "$batch" bash -c '"${@:2}" >"$(mktemp "$1/XXXXXX")" 2>&1' batch "$found" \
  "${run[@]}" "${args[@]}" <"$files" || code=$?
find "$found" -type f -exec cat {} +
exit "$code"
