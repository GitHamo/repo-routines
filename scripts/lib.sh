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

# Writes a step output: out NAME VALUE.
out() { printf '%s=%s\n' "$1" "$2" >> "${GITHUB_OUTPUT:-/dev/stdout}"; }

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

# Stops when a config (merged file $1) or an override file uses a name from an earlier kit version.
# Such a setting would be ignored silently, so say what replaces it.
refuse_old_names() {
  local cfg="$1" found="" old new
  while read -r old new; do
    if [ -f ".routines/overrides/$old.md" ] ||
       [ "$(NAME="$old" yq -r '.models // {} | has(strenv(NAME))' "$cfg")" = true ]; then
      found+=" $old -> $new;"
    fi
  done <<'NAMES'
reviewer-scan auditor
tester-issues triager
tester-prs tester
reviewer-prs reviewer
fixer implementer
NAMES
  while read -r old new; do
    if [ "$(NAME="$old" yq -r 'eval("." + strenv(NAME)) != null' "$cfg")" = true ]; then
      found+=" $old -> $new;"
    fi
  done <<'NAMES'
roles_enabled routines_enabled, which lists routines such as triage-issues, not roles
labels.verified labels.ready
labels.todo labels.shortlist, or labels.ready if that label means that triage is finished
labels.human labels.needs_decision for questions to you, labels.ready_for_human for work a human does
limits.todo_wip nothing: remove it, the planner no longer fills a queue
NAMES
  [ -n "$found" ] || return 0
  echo "::error::Names changed in the kit. Update .routines/config.yml (models, labels, limits, routines_enabled) and .routines/overrides/:$found"
  return 1
}
