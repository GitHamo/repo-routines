#!/usr/bin/env bash
# Shared helpers. Source this file; do not run it.
# Needs mikefarah yq v4 (preinstalled on GitHub's ubuntu runners).

: "${KIT:?KIT must point at the repo-routines checkout}"

# Merged config written by read-config.sh. Falls back to merging on the fly.
routines_config() {
  if [ -n "${ROUTINES_CONFIG:-}" ] && [ -f "$ROUTINES_CONFIG" ]; then
    printf '%s\n' "$ROUTINES_CONFIG"
    return
  fi
  local project="${PROJECT_CONFIG:-.routines/config.yml}"
  local merged="${RUNNER_TEMP:-/tmp}/routines-config.yml"
  # shellcheck disable=SC2016
  yq eval-all '. as $item ireduce ({}; . * $item)' "$KIT/defaults.yml" "$project" > "$merged"
  if [ -z "$(yq -r '.repo' "$merged")" ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then
    REPO="$GITHUB_REPOSITORY" yq -i '.repo = strenv(REPO)' "$merged"
  fi
  printf '%s\n' "$merged"
}

# Value of a dotted config path, or empty.
config_get() {
  local key="$1" cfg
  cfg="$(routines_config)"
  KEY="$key" yq -r 'eval("." + strenv(KEY)) // "" | select(tag != "!!map" and tag != "!!seq")' "$cfg" 2>/dev/null || true
}

# Replace {{dotted.keys}} with config values. Reads stdin.
#   render strict  -> exit 3 if any placeholder is empty
#   render lenient -> empty placeholders become "(not configured)"
render() {
  local mode="$1" text key value
  text="$(cat)"
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    value="$(config_get "$key")"
    if [ -z "$value" ]; then
      [ "$mode" = strict ] && return 3
      value="(not configured)"
    fi
    text="${text//"{{$key}}"/"$value"}"
  done < <(grep -oE '\{\{[a-z_][a-z0-9_.]*\}\}' <<<"$text" | sort -u | tr -d '{}')
  printf '%s\n' "$text"
}
