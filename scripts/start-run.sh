#!/usr/bin/env bash
# Decides what a run does, before any session starts. Takes the name the run was started with
# (REQUESTED: a routine, a v3 role name, or labels) and optionally a NUMBER of an issue or pull request.
# Writes the step outputs routine and number, and deadline: when the run must end, in seconds since
# 1970. An empty routine means: end successfully, do nothing.
# Fails when the name is unknown, the routine is not built yet, or the number or config is wrong.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

requested="${REQUESTED:-}"
number="${NUMBER:-}"
routines="$KIT/contracts/routines.yml"
project="${PROJECT_CONFIG:-.routines/config.yml}"

stop() { echo "::error::$1"; exit 1; }
end_without_changes() { echo "::notice::$1"; out routine ""; out number ""; exit 0; }
known() { NAME="$1" yq -e '.routines | has(strenv(NAME))' "$routines" > /dev/null 2>&1; }
is_v3_name() { NAME="$1" yq -e '.v3_names | has(strenv(NAME))' "$routines" > /dev/null 2>&1; }
v3_name() { NAME="$1" yq -r '.v3_names[strenv(NAME)]' "$routines"; }
field() { NAME="$routine" FIELD="$1" yq -r '.routines[strenv(NAME)][strenv(FIELD)] // ""' "$routines"; }

routine="$requested"
if is_v3_name "$requested"; then
  routine="$(v3_name "$requested")"
  [ -n "$routine" ] || end_without_changes "'$requested' is no longer started on its own; its work is part of other routines. Nothing to do."
  echo "'$requested' is the v3 name of the routine '$routine'."
elif [ "$requested" != labels ] && ! known "$requested"; then
  stop "Unknown routine '$requested'. Use one of: $(yq -r '.routines | keys | join(", ")' "$routines"), or labels."
fi

if [ -n "$number" ]; then
  takes=""
  if [ "$routine" != labels ]; then takes="$(field takes)"; fi
  [ -n "$takes" ] || stop "'$routine' takes no issue or pull request number."
  [[ "$number" =~ ^[1-9][0-9]*$ ]] || stop "The number of the ${takes/-/ } must be a whole number, such as 12."
fi

[ -f "$project" ] || stop "Missing $project in this repository"
unset ROUTINES_CONFIG
cfg="$(routines_config)"
refuse_old_names "$cfg" || exit 1

[ "$(yq -r '.routines_enabled | tag' "$cfg")" = '!!seq' ] || stop "routines_enabled in $project must be a list, such as [triage-issues]"
enabled=false
while IFS= read -r name; do
  if is_v3_name "$name"; then
    new="$(v3_name "$name")"
    stop "routines_enabled in $project lists routines, not roles. Change: $name -> ${new:-nothing, remove it}"
  fi
  known "$name" || stop "routines_enabled in $project names an unknown routine: '$name'"
  if [ "$name" = "$routine" ]; then enabled=true; fi
done < <(yq -r '.routines_enabled[]' "$cfg")

if [ "$routine" != labels ]; then
  [ "$enabled" = true ] || end_without_changes "The routine '$routine' is not in routines_enabled for this repository. Nothing was changed."
  [ "$(field built)" = true ] || stop "The routine '$routine' is not built yet in this version of the kit."
fi

# When the run must end: at the end of the project's time window when it starts inside that window, and
# after run_minutes otherwise.
started="$(now)"
deadline=$((started + run_minutes * 60))
opens="$(config_get time_window.start)"
closes="$(config_get time_window.end)"
zone="$(config_get time_window.timezone)"
# Seconds in "HH:MM" or "HH:MM:SS".
seconds() { local h m s; IFS=: read -r h m s <<<"$1"; echo $((10#$h * 3600 + 10#$m * 60 + 10#${s:-0})); }
# The time and the offset from UTC in the project's time zone at moment $1, both in seconds.
local_time() {
  local text sign
  text="$(AT="$1" ZONE="$zone" yq -n 'env(AT) | from_unix | tz(strenv(ZONE)) | format_datetime("15:04:05 -07:00")' | tr -d '\r')" || return 1
  sign="${text:9:1}"
  echo "$(seconds "${text:0:8}") ${sign/+/}$(seconds "${text:10}")"
}
if [ -n "$opens$closes" ]; then
  for value in "$opens" "$closes"; do
    [[ "$value" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || stop "time_window in $project needs start and end as \"HH:MM\", from 00:00 to 23:59. Found: '$value'"
  done
  [ "$opens" != "$closes" ] || stop "time_window in $project starts and ends at the same time"
  local_start="$(local_time "$started")" || stop "time_window.timezone '$zone' is not known on this machine. Use a name such as Europe/Berlin; the machine needs time zone data (tzdata)."
  # Both count from the start of the window, also over midnight.
  since_open=$(((${local_start% *} - $(seconds "$opens") + 86400) % 86400))
  length=$((($(seconds "$closes") - $(seconds "$opens") + 86400) % 86400))
  if [ "$since_open" -lt "$length" ]; then
    deadline=$((started + length - since_open))
    # Summer time may start or end inside the window.
    local_end="$(local_time "$deadline")"
    deadline=$((deadline + ${local_start#* } - ${local_end#* }))
  fi
fi

out routine "$routine"
out number "$number"
out deadline "$deadline"
echo "This run may take $(((deadline - started) / 60)) minutes"
echo "Starting $routine${number:+ for #$number}"
