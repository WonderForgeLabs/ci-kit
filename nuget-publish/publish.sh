#!/usr/bin/env bash
# Packs the projects in PROJECTS (one a line) and pushes the packages to SOURCE. A
# version that the source already has is left alone, so a run can be repeated.
#
# VERSION, or a tag such as v1.2.3, sets the version. With neither, each project has its own.
# API_KEY, PACK_ARGS and PUSH_ARGS come from the action.
set -euo pipefail

version="${VERSION:-}"
if [ -z "$version" ] && [ "${GITHUB_REF_TYPE:-}" = tag ] && [[ "${GITHUB_REF_NAME:-}" == v[0-9]* ]]; then version="${GITHUB_REF_NAME#v}"; fi
read -ra pack <<<"$(tr '\n' ' ' <<<"${PACK_ARGS:-}")"
read -ra push <<<"$(tr '\n' ' ' <<<"${PUSH_ARGS:-}")"
[ -z "$version" ] || pack+=("-p:Version=$version")

out=$(mktemp -d "${RUNNER_TEMP:?}/ci-kit-nuget-XXXX")
count=0
while IFS= read -r project; do
  project="${project#"${project%%[![:space:]]*}"}"
  project="${project%"${project##*[![:space:]]}"}"
  [ -n "$project" ] || continue
  dotnet pack "$project" --configuration Release --output "$out" "${pack[@]}"
  count=$((count + 1))
done <<<"${PROJECTS:?}"

shopt -s nullglob
packages=("$out"/*.nupkg)
if [ "$count" -eq 0 ] || [ "${#packages[@]}" -lt "$count" ]; then
  echo "::error::$count projects made ${#packages[@]} packages"
  exit 1
fi
for package in "${packages[@]}"; do
  dotnet nuget push "$package" --source "${SOURCE:?}" --skip-duplicate ${API_KEY:+--api-key "$API_KEY"} "${push[@]}"
done
