#!/usr/bin/env bash
# Publishes the npm package in the current directory. A version that the registry
# already has is left alone, so a run can be repeated.
#
# VERSION, or a tag such as v1.2.3, sets the version. With neither, package.json has it.
# REGISTRY, TOKEN, JOB_TOKEN, INSTALL_ARGS and PUBLISH_ARGS come from the action.
set -euo pipefail

# The job's own token goes to GitHub's registry and to no other.
if [ -z "${TOKEN:-}" ] && [ "${REGISTRY%/}" = https://npm.pkg.github.com ]; then TOKEN="${JOB_TOKEN:-}"; fi
export NODE_AUTH_TOKEN="${TOKEN:-}"
unset TOKEN JOB_TOKEN

version="${VERSION:-}"
if [ -z "$version" ] && [ "${GITHUB_REF_TYPE:-}" = tag ] && [[ "${GITHUB_REF_NAME:-}" == v[0-9]* ]]; then version="${GITHUB_REF_NAME#v}"; fi
name=$(jq -er .name package.json) || { echo "::error::No name in package.json"; exit 1; }
if [ -n "$version" ]; then
  npm version --no-git-tag-version --allow-same-version "$version" >/dev/null
else
  version=$(jq -er .version package.json) || { echo "::error::No version in package.json, and no tag"; exit 1; }
fi

# For a version that is not there, npm prints nothing and succeeds, or fails with E404
# when the package is new. Any other failure is a registry that cannot be read.
status=0
err=$(mktemp "${RUNNER_TEMP:-/tmp}/ci-kit-npm-XXXX")
out=$(npm view "$name@$version" version --registry "${REGISTRY:?}" --json 2>"$err") || status=$?
if [ "$status" -eq 0 ] && [ "$(jq -r 'if type == "array" then last else . end' <<<"$out" 2>/dev/null)" = "$version" ]; then
  echo "$name@$version is already published"
  exit 0
elif [ "$status" -ne 0 ] && ! grep -q E404 "$err" - <<<"$out"; then
  echo "::error::Could not ask $REGISTRY for $name@$version: $(tr '\n' ' ' <"$err")"
  exit 1
fi

read -ra install <<<"$(tr '\n' ' ' <<<"${INSTALL_ARGS:-}")"
read -ra publish <<<"$(tr '\n' ' ' <<<"${PUBLISH_ARGS:-}")"
if [ -f package-lock.json ]; then npm ci "${install[@]}"; fi
npm run build --if-present
# npm refuses a prerelease without a tag, so that it does not become `latest`.
if [[ "$version" == *-* ]] && [[ " ${publish[*]} " != *" --tag"* ]]; then publish+=(--tag next); fi
npm publish --registry "$REGISTRY" "${publish[@]}"
echo "Published $name@$version"
