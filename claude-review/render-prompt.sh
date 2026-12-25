#!/usr/bin/env bash
# Prints a prompt template with its placeholders filled in from the environment:
# {{REPO}}, {{PR_NUMBER}}, {{HEAD_SHA}}, {{SUMMARY_ID}}, {{PATHS}}, {{ABOUT}},
# {{FOCUS}}, {{ISSUE_LABEL}}, {{MARKER}}, {{INSTRUCTIONS}}, {{KIT}} and {{KIT_VERSION}}.
#
#   render-prompt.sh TEMPLATE
#
# Exits 1 when a placeholder has no value, or is not one of these, so a prompt
# never reaches the model with a hole in it.
set -euo pipefail

text=$(cat "$1")
names=(REPO PR_NUMBER HEAD_SHA SUMMARY_ID PATHS ABOUT FOCUS ISSUE_LABEL MARKER INSTRUCTIONS KIT KIT_VERSION)
mapfile -t placeholders < <(grep -oE '\{\{[A-Z_]+\}\}' <<<"$text" | sort -u)
for used in "${placeholders[@]}"; do
  name="${used//[\{\}]/}"
  if [[ " ${names[*]} " != *" $name "* ]] || [ -z "${!name:-}" ]; then
    echo "render-prompt: $1 uses $used, which has no value" >&2
    exit 1
  fi
done

# One pass over the text, so a placeholder inside a repo's own focus text stays
# as written.
while [[ "$text" =~ \{\{([A-Z_]+)\}\} ]]; do
  name="${BASH_REMATCH[1]}"
  printf '%s%s' "${text%%"{{$name}}"*}" "${!name}"
  text="${text#*"{{$name}}"}"
done
printf '%s\n' "$text"
