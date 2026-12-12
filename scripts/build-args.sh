#!/usr/bin/env bash
# Prints the Claude CLI arguments for one role from policies/<role>.yml.
# Tools whose {{placeholders}} are not configured for this project are dropped.
set -euo pipefail
: "${ROLE:?ROLE is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

policy="$KIT/policies/$ROLE.yml"

model="$(ROLE="$ROLE" yq -r '.models[strenv(ROLE)] // ""' "$(routines_config)")"
[ -n "$model" ] || model="$(yq -r '.claude.model' "$policy")"
turns="$(yq -r '.claude.max_turns' "$policy")"

quote() { local s="${1//\\/\\\\}"; printf '"%s"' "${s//\"/\\\"}"; }

tool_list() {
  local field="$1" tool rendered list=""
  while IFS= read -r tool; do
    [ -n "$tool" ] || continue
    if ! rendered="$(printf '%s' "$tool" | render strict)"; then
      echo "::notice::${ROLE}: skipping '$tool' (not configured for this project)" >&2
      continue
    fi
    list+=" $(quote "$rendered")"
  done < <(yq -r "(.claude.${field} // [])[]" "$policy")
  printf '%s' "$list"
}

allowed="$(tool_list allowed_tools)"
disallowed="$(tool_list disallowed_tools)"

args="--model $(quote "$model") --max-turns ${turns}"
[ -n "$allowed" ] && args+=" --allowedTools${allowed}"
[ -n "$disallowed" ] && args+=" --disallowedTools${disallowed}"
printf '%s\n' "$args"
