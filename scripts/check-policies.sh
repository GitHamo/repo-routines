#!/usr/bin/env bash
# Checks that every role has a role file, a policy and a model, that every session in run-role.yml is
# its own job, limited to 55 minutes and to the time the run has left, with exactly the GitHub permissions of its role's policy, and
# that each routine calls the roles of contracts/routines.yml in that order, in each of its rounds. Also that every
# workflow, action, policy and contract can be read as YAML: actionlint does not read the actions.
set -euo pipefail
KIT="${KIT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
workflow="$KIT/.github/workflows/run-role.yml"
routines="$KIT/contracts/routines.yml"
fail=0

for file in "$KIT"/.github/workflows/*.yml "$KIT"/.github/actions/*/action.yml "$KIT"/policies/*.yml "$KIT"/contracts/*.yml "$KIT/defaults.yml"; do
  yq '.' "$file" > /dev/null || { echo "FAIL ${file#"$KIT/"}: is not valid YAML"; exit 1; }
done

# In an expression GitHub reads the output of a skipped step as 0, so `!= '0'` is false for it. format() makes it text.
# The actions have steps that only some roles run. In run-role.yml the step `time` always runs before it is asked.
for file in "$KIT"/.github/actions/*/action.yml; do
  if grep -nE "steps\.[a-z_-]+\.outputs\.[a-z_-]+ *[!=]= *'0'" "$file"; then
    echo "FAIL ${file#"$KIT/"}: compares the output of a step with '0'; write format('{0}', steps.ID.outputs.NAME)"; fail=1
  fi
done

for policy in "$KIT"/policies/*.yml; do
  role="$(basename "$policy" .yml)"
  [ "$(yq -r '.role' "$policy")" = "$role" ] || { echo "FAIL $role: policy 'role:' does not match file name"; fail=1; }
  [ -f "$KIT/roles/$role.md" ] || { echo "FAIL $role: missing roles/$role.md"; fail=1; }
  case "$(ROLE="$role" yq -r '.models[strenv(ROLE)] // ""' "$KIT/defaults.yml")" in
    haiku|sonnet|opus) ;;
    *) echo "FAIL $role: no model (haiku, sonnet or opus) in defaults.yml models:"; fail=1 ;;
  esac
  if [ "$(yq -r '.claude | has("model")' "$policy")" = true ]; then
    echo "FAIL $role: model belongs in defaults.yml models:, not in the policy"; fail=1
  fi
done

# Sessions: the jobs in run-role.yml that run a role. One line per session, in the order of the file; the
# fields are separated by a character no name contains. `timed`: the session may take only the minutes that
# scripts/session-time.sh worked out from the end of the run.
sessions="$(yq -o=json -I0 '.' "$workflow" | jq -r '.jobs | to_entries[]
  | [.value.steps[]? | select((.uses // "") | test("/run-role$"))] as $runs | select($runs != [])
  | $runs[0] as $run | .value.steps as $steps
  | [ .key, ($runs | length), $run.with.role, .value["timeout-minutes"], $run.with.number // "",
      ([.value.if // "" | scan("outputs\\.routine == \u0027([^\u0027]*)\u0027")[0]] | join(" ")),
      ([.value.needs] | flatten | join(" ")),
      ($run["timeout-minutes"] == "${{ fromJSON(steps.time.outputs.minutes) }}" and ($run.if // "" | contains("steps.time.outputs.minutes != \u00270\u0027"))
        and any($steps[]; .id == "time" and .env.DEADLINE == "${{ needs.start.outputs.deadline }}" and (.run | contains("session-time.sh")))),
      (.value.permissions | tojson) ] | map(tostring) | join("\u001f")' | tr -d '\r')"
of_routine() { NAME="$1" yq -r ".routines[strenv(NAME)] | $2" "$routines"; }
in_list() { [[ " $2 " == *" $1 "* ]]; }

while IFS=$'\x1f' read -r session count role minutes _ belongs _ timed have; do
  if [ "$count" != 1 ]; then echo "FAIL $session: runs $count sessions in one job"; fail=1; continue; fi
  if [ "$minutes" != 55 ]; then echo "FAIL $session: must be limited to 55 minutes"; fail=1; fi
  if [ "$timed" != true ]; then echo "FAIL $session: must not get more time than the run has left"; fail=1; fi
  [ -n "$belongs" ] || { echo "FAIL $session: belongs to no routine"; fail=1; }
  if [ ! -f "$KIT/policies/$role.yml" ]; then echo "FAIL $session: unknown role '$role'"; fail=1; continue; fi
  want="$(yq -o=json -I0 '.github' "$KIT/policies/$role.yml" | tr -d '\r')"
  if jq -en --argjson want "$want" --argjson have "$have" '$want == $have' > /dev/null; then
    echo "ok   $session  $have"
  else
    echo "FAIL $session: job permissions $have != policy $want of $role"; fail=1
  fi
done <<<"$sessions"

# Each routine calls known roles in the agreed order, each session after the one before it. A routine with
# rounds repeats the roles from the implementer on.
while IFS= read -r routine; do
  agreed="$(of_routine "$routine" '.roles | join(" ")')"
  takes="$(of_routine "$routine" '.takes // ""')"
  rounds="$(of_routine "$routine" '.rounds // 1')"
  for role in $agreed; do
    [ -f "$KIT/policies/$role.yml" ] || { echo "FAIL $routine: unknown role '$role'"; fail=1; }
  done
  round="implementer${agreed#*implementer}"
  for ((i = 1; i < rounds; i++)); do agreed+=" $round"; done
  called="" previous=""
  while IFS=$'\x1f' read -r session count role _ number belongs needs _ _; do
    if [ "$count" != 1 ] || ! in_list "$routine" "$belongs"; then continue; fi
    called+="${called:+ }$role"
    if [ -n "$previous" ] && ! in_list "$previous" "$needs"; then
      echo "FAIL $session: must need $previous, the session before it in $routine"; fail=1
    fi
    if [ -n "$takes" ] && [ -z "$number" ]; then
      echo "FAIL $session: does not pass on the number $routine can be started for"; fail=1
    fi
    previous="$session"
  done <<<"$sessions"
  if [ "$(of_routine "$routine" '.built')" = true ]; then
    if [ "$called" = "$agreed" ]; then echo "ok   $routine calls $agreed"; else
      echo "FAIL $routine: calls ${called:-no role}, agreed is $agreed"; fail=1
    fi
  elif [ -n "$called" ]; then
    echo "FAIL $routine: has sessions, but contracts/routines.yml says it is not built"; fail=1
  fi
done < <(yq -r '.routines | keys | .[]' "$routines" | tr -d '\r')
if [ "$(yq -r '.routines | keys | sort | join(" ")' "$routines")" != "$(yq -r '.routines_enabled | sort | join(" ")' "$KIT/defaults.yml")" ]; then
  echo "FAIL defaults.yml routines_enabled must list every routine of contracts/routines.yml"; fail=1
fi

# The count of rounds belongs to the pull request, whichever routine works on it (scripts/next-step.sh).
if [ "$(yq '[.routines[].rounds | select(. != null)] | unique | length' "$routines")" != 1 ]; then
  echo "FAIL contracts/routines.yml: all routines with rounds must allow the same number"; fail=1
fi

# Every Skill(<name>) a policy allows must be listed in contracts/skills.yml, because the host
# installs exactly that list. (grep keeps this check independent of the yq flavour.)
listed="$(sed -n '/^  skills:/,$p' "$KIT/contracts/skills.yml" | grep -oE '^    [a-z0-9-]+:' | tr -d ' :')"
while IFS= read -r used; do
  [ -n "$used" ] || continue
  if grep -qx "$used" <<<"$listed"; then echo "ok   skill $used"; else
    echo "FAIL skill '$used' is allowed in a policy but not listed in contracts/skills.yml"; fail=1
  fi
done < <(grep -hoE '^[[:space:]]*-[[:space:]]*Skill\([a-z0-9-]+\)' "$KIT"/policies/*.yml | sed -E 's/.*Skill\(([a-z0-9-]+)\).*/\1/' | sort -u)

exit "$fail"
