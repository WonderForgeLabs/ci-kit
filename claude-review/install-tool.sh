#!/usr/bin/env bash
# Installs the Claude Code or bun version that the pinned claude-code-action
# would install itself, and writes `path=<binary>` to $GITHUB_OUTPUT.
#
#   install-tool.sh claude|bun
#
# The action downloads both with few or no retries, so a short outage fails the
# review. This retries with backoff for up to 10 minutes and checks the SHA-256
# that the publisher lists. On any failure it warns, writes nothing and exits 0:
# the action then installs the tool itself.
#
# The version is read from the action's own files, so it follows the pin.
# CI_KIT_ACTIONS_DIR, CI_KIT_BUDGET and CI_KIT_DELAY are for the tests.
set -euo pipefail

tool="${1:?usage: install-tool.sh claude|bun}"
actions="${CI_KIT_ACTIONS_DIR:-$(dirname "${RUNNER_WORKSPACE:?}")/_actions}"
deadline=$((SECONDS + ${CI_KIT_BUDGET:-600}))
dir="${RUNNER_TEMP:?}/ci-kit-$tool"
mkdir -p "$dir"

give_up() {
  echo "::warning::$1. The action installs $tool itself."
  exit 0
}

# fetch URL FILE: retries 429, 408, 5xx and connection failures until the
# deadline. Any other status fails at once.
fetch() {
  local url="$1" out="$2" hdr="$dir/headers" delay="${CI_KIT_DELAY:-5}" code wait after when
  while :; do
    code=$(curl -sS -L --connect-timeout 20 --max-time 300 -D "$hdr" -o "$out" -w '%{http_code}' "$url") || code=000
    case "$code" in
      200) return 0 ;;
      429 | 408 | 5?? | 000) ;;
      *) echo "$url answered HTTP $code"; return 1 ;;
    esac
    wait=$((delay + RANDOM % (delay + 1)))
    if [ "$code" = 429 ]; then
      # Seconds, or an HTTP date (RFC 9110, section 10.2.3).
      after=$(grep -i '^retry-after:' "$hdr" | tail -n 1 | cut -d: -f2- | tr -d '\r ' || true)
      if [[ "$after" =~ ^[0-9]+$ ]]; then
        wait="$after"
      elif [ -n "$after" ]; then
        after=$(grep -i '^retry-after:' "$hdr" | tail -n 1 | cut -d: -f2- | tr -d '\r')
        if when=$(date -d "$after" +%s 2>/dev/null) && [ "$when" -gt "$(date +%s)" ]; then
          wait=$((when - $(date +%s)))
        fi
      fi
    fi
    if [ $((SECONDS + wait)) -ge "$deadline" ]; then
      echo "$url: HTTP $code, and no time left to retry"
      return 1
    fi
    echo "$url: HTTP $code, retrying in ${wait}s"
    sleep "$wait"
    delay=$((delay * 2 > 60 ? 60 : delay * 2))
  done
}

# version FILE PATTERN: the one X.Y.Z that every downloaded copy of the action names.
version() {
  local found
  mapfile -t found < <(grep -hoE "$2" "$actions"/anthropics/claude-code-action/*/"$1" 2>/dev/null \
    | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sort -u || true)
  [ "${#found[@]}" -eq 1 ] || return 1
  printf '%s' "${found[0]}"
}

machine=$(uname -m)
case "$tool" in
  claude)
    v=$(version src/entrypoints/run.ts 'claudeCodeVersion = "[0-9]+\.[0-9]+\.[0-9]+"') \
      || give_up "Could not read the action's Claude Code version"
    case "$machine" in
      x86_64) platform=linux-x64 ;;
      aarch64) platform=linux-arm64 ;;
      *) give_up "No Claude Code build for $machine" ;;
    esac
    base="https://downloads.claude.ai/claude-code-releases/$v"
    fetch "$base/manifest.json" "$dir/manifest.json" || give_up "Could not read the Claude Code $v manifest"
    sum=$(jq -r --arg p "$platform" '.platforms[$p].checksum // empty' "$dir/manifest.json" || true)
    file="$dir/claude" url="$base/$platform/claude" binary="$dir/claude"
    ;;
  bun)
    v=$(version action.yml '^[[:space:]]*bun-version:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+') \
      || give_up "Could not read the action's bun version"
    case "$machine" in
      x86_64) asset=bun-linux-x64 ;;
      aarch64) asset=bun-linux-aarch64 ;;
      *) give_up "No bun build for $machine" ;;
    esac
    command -v unzip >/dev/null || give_up "unzip is not on this runner"
    base="https://github.com/oven-sh/bun/releases/download/bun-v$v"
    fetch "$base/SHASUMS256.txt" "$dir/sums" || give_up "Could not read bun $v's checksums"
    sum=$(awk -v f="$asset.zip" '$2 == f { print $1 }' "$dir/sums")
    file="$dir/$asset.zip" url="$base/$asset.zip" binary="$dir/$asset/bun"
    ;;
  *) echo "usage: install-tool.sh claude|bun" >&2; exit 2 ;;
esac

[[ "$sum" =~ ^[a-f0-9]{64}$ ]] || give_up "No checksum is listed for $tool $v"
fetch "$url" "$file" || give_up "Could not download $tool $v"
if ! echo "$sum  $file" | sha256sum -c --quiet - >/dev/null 2>&1; then
  rm -f "$file"
  give_up "$tool $v failed its checksum"
fi
if [ "$tool" = bun ]; then unzip -q -o "$file" -d "$dir" || give_up "Could not unpack bun $v"; fi
chmod +x "$binary"
"$binary" --version || give_up "$tool $v does not run here"
echo "path=$binary" >> "$GITHUB_OUTPUT"
