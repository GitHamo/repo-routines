#!/usr/bin/env bash
# Prints the Claude CLI arguments for one role from policies/<role>.yml.
# Tools whose {{placeholders}} are not configured for this project are dropped.
set -euo pipefail
: "${ROLE:?ROLE is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

policy="$KIT/policies/$ROLE.yml"

# Model comes from the models table in defaults.yml (a project may override one role).
model="$(ROLE="$ROLE" yq -r '.models[strenv(ROLE)] // ""' "$(routines_config)")"
case "$model" in
  haiku|sonnet|opus) ;;
  *) echo "::error::No valid model for role '$ROLE' (got '$model'; use haiku, sonnet or opus)" >&2; exit 1 ;;
esac
turns="$(yq -r '.claude.max_turns' "$policy")"

# ARGS_FILE (optional): also write the arguments there, NUL-separated, for running the CLI directly.

quote() { local s="${1//\\/\\\\}"; printf '"%s"' "${s//\"/\\\"}"; }

tool_list() {
  local field="$1" tool rendered list=""
  local -n out="$2"
  while IFS= read -r tool; do
    [ -n "$tool" ] || continue
    if ! rendered="$(printf '%s' "$tool" | render strict)"; then
      echo "::notice::${ROLE}: skipping '$tool' (not configured for this project)" >&2
      continue
    fi
    list+=" $(quote "$rendered")"
    out+=("$rendered")
  done < <(yq -r "(.claude.${field} // [])[]" "$policy")
  printf '%s' "$list"
}

allowed_argv=() disallowed_argv=()
# Not in $(...): the arrays must be filled in this shell, so the text goes through a file.
text="$(mktemp)"
tool_list allowed_tools allowed_argv > "$text";       allowed="$(cat "$text")"
tool_list disallowed_tools disallowed_argv > "$text"; disallowed="$(cat "$text")"
rm -f "$text"

args="--model $(quote "$model") --max-turns ${turns}"
[ -n "$allowed" ] && args+=" --allowedTools${allowed}"
[ -n "$disallowed" ] && args+=" --disallowedTools${disallowed}"
printf '%s\n' "$args"

if [ -n "${ARGS_FILE:-}" ]; then
  argv=(--model "$model" --max-turns "$turns")
  if [ ${#allowed_argv[@]} -gt 0 ]; then argv+=(--allowedTools "${allowed_argv[@]}"); fi
  if [ ${#disallowed_argv[@]} -gt 0 ]; then argv+=(--disallowedTools "${disallowed_argv[@]}"); fi
  printf '%s\0' "${argv[@]}" > "$ARGS_FILE"
fi
