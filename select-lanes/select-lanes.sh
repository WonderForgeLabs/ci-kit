#!/usr/bin/env bash
# Prints which path-selected CI lanes a change needs, one `<lane>=true|false`
# line per lane in config order, then `docs_only=true|false`. Reads the changed
# paths on stdin (changed-paths.sh) and the lane rules from a config file.
#
#   select-lanes.sh [--config FILE] [all]
#
# With `all`, every lane is true and docs_only is false: use it for a push, a
# schedule, a dispatch, or a diff that cannot be read. The config defaults to
# $CI_LANES_CONFIG, then .github/ci-lanes.conf.
#
# Config format, one rule per line; blank lines and `#` lines are ignored:
#
#   def  <name> = <ERE>   a named fragment, used by later rules as ${name}
#   lane <name> = <ERE>   a lane: true when any non-docs path matches the ERE
#   docs = <ERE>          paths that are docs; they select no lane
#   keep = <ERE>          paths that are never docs, even when `docs` matches
#
# A rule can use ${name} for any `def` or `lane` defined above it. The value is
# inserted as written, so wrap it in a group where precedence matters. A lane
# that follows another lane is `(${a})|(<more>)`.
#
# docs_only is true when the diff is not empty and every path is docs. Without
# a `docs` rule no path is docs.
#
# Exit 2 on a config error: a bad line, an unknown ${name}, or a duplicate name.
# A config error must not read as "no lanes".
set -euo pipefail

config="${CI_LANES_CONFIG:-.github/ci-lanes.conf}"
mode=paths
while [ $# -gt 0 ]; do
  case "$1" in
    --config) config="${2:?--config needs a file}"; shift 2 ;;
    all) mode=all; shift ;;
    *) echo "select-lanes: unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -r "$config" ] || { echo "select-lanes: cannot read config $config" >&2; exit 2; }

declare -A vars=()
lanes=()
docs=''
keep=''

expand() { # $1 value, $2 line number
  local value="$1" name
  while [[ "$value" =~ \$\{([a-z_][a-z0-9_]*)\} ]]; do
    name="${BASH_REMATCH[1]}"
    if [ -z "${vars[$name]+set}" ]; then
      echo "select-lanes: $config:$2: unknown \${$name}" >&2
      exit 2
    fi
    value="${value//"\${$name}"/${vars[$name]}}"
  done
  printf '%s' "$value"
}

n=0
while IFS= read -r line || [ -n "$line" ]; do
  n=$((n + 1))
  [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
  if [[ "$line" =~ ^[[:space:]]*(def|lane)[[:space:]]+([a-z_][a-z0-9_]*)[[:space:]]*=[[:space:]]*(.*[^[:space:]])[[:space:]]*$ ]]; then
    kind="${BASH_REMATCH[1]}" name="${BASH_REMATCH[2]}" value="${BASH_REMATCH[3]}"
    if [ -n "${vars[$name]+set}" ] || [ "$name" = docs_only ]; then
      echo "select-lanes: $config:$n: duplicate or reserved name $name" >&2
      exit 2
    fi
    value=$(expand "$value" "$n")
    vars[$name]="$value"
    if [ "$kind" = lane ]; then lanes+=("$name"); fi
  elif [[ "$line" =~ ^[[:space:]]*(docs|keep)[[:space:]]*=[[:space:]]*(.*[^[:space:]])[[:space:]]*$ ]]; then
    value=$(expand "${BASH_REMATCH[2]}" "$n")
    if [ "${BASH_REMATCH[1]}" = docs ]; then docs="$value"; else keep="$value"; fi
  else
    echo "select-lanes: $config:$n: cannot parse: $line" >&2
    exit 2
  fi
done <"$config"

[ "${#lanes[@]}" -gt 0 ] || { echo "select-lanes: $config defines no lane" >&2; exit 2; }

if [ "$mode" = all ]; then
  for lane in "${lanes[@]}"; do echo "$lane=true"; done
  echo "docs_only=false"
  exit 0
fi

paths=$(cat)
if [ -n "$docs" ]; then
  code=$(grep -vE -- "$docs" <<<"$paths" || true)
  if [ -n "$keep" ]; then
    code+=$'\n'$(grep -E -- "$keep" <<<"$paths" || true)
  fi
else
  code="$paths"
fi
# Drop blank lines, so an empty diff is an empty `code`.
code=$(grep -v '^$' <<<"$code" || true)

for lane in "${lanes[@]}"; do
  if grep -qE -- "${vars[$lane]}" <<<"$code"; then echo "$lane=true"; else echo "$lane=false"; fi
done
if [ -n "$paths" ] && [ -z "$code" ]; then
  echo "docs_only=true"
else
  echo "docs_only=false"
fi
