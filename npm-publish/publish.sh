#!/usr/bin/env bash
# Publishes the npm package in the current directory. A version that the registry
# already has is left alone, so a run can be repeated.
#
# VERSION, or a v* tag, sets the version. With neither, package.json has it.
# REGISTRY, NODE_AUTH_TOKEN, INSTALL_ARGS and PUBLISH_ARGS come from the action.
set -euo pipefail

version="${VERSION:-}"
if [ -z "$version" ] && [ "${GITHUB_REF_TYPE:-}" = tag ]; then version="${GITHUB_REF_NAME#v}"; fi
name=$(jq -er .name package.json) || { echo "::error::No name in package.json"; exit 1; }
if [ -n "$version" ]; then
  npm version --no-git-tag-version --allow-same-version "$version" >/dev/null
else
  version=$(jq -er .version package.json) || { echo "::error::No version in package.json, and no tag"; exit 1; }
fi

# A registry that cannot be read is not a registry without the package.
status=0
out=$(npm view "$name@$version" version --registry "${REGISTRY:?}" --json 2>&1) || status=$?
if [ "$status" -eq 0 ] && [ -n "$out" ]; then
  echo "$name@$version is already published"
  exit 0
elif [ "$status" -ne 0 ] && ! grep -q E404 <<<"$out"; then
  echo "::error::Could not ask ${REGISTRY} for $name@$version: $out"
  exit 1
fi

read -ra install <<<"$(tr '\n' ' ' <<<"${INSTALL_ARGS:-}")"
read -ra publish <<<"$(tr '\n' ' ' <<<"${PUBLISH_ARGS:-}")"
if [ -f package-lock.json ]; then npm ci "${install[@]}"; fi
npm run build --if-present
npm publish --registry "$REGISTRY" "${publish[@]}"
echo "Published $name@$version"
