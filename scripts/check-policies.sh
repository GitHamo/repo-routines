#!/usr/bin/env bash
# Checks that every role has a role file, a policy and a model, that every session in run-role.yml is
# its own job, limited to 55 minutes, with exactly the GitHub permissions of its role's policy, and
# that each routine calls the roles of contracts/routines.yml in that order.
set -euo pipefail
KIT="${KIT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
workflow="$KIT/.github/workflows/run-role.yml"
routines="$KIT/contracts/routines.yml"
fail=0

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

# Sessions: the jobs in run-role.yml that run a role.
session_steps='[.steps[] | select((.uses // "") | test("/run-role$"))]'
job() { JOB="$1" yq -o=json -I0 ".jobs[strenv(JOB)] | $2" "$workflow"; }
job_text() { JOB="$1" yq -r ".jobs[strenv(JOB)] | $2" "$workflow"; }
routines_of() { job_text "$1" '.if // ""' | grep -oE "outputs\.routine == '[^']*'" | sed -E "s/.*'(.*)'/\1/" || true; }
of_routine() { NAME="$1" yq -r ".routines[strenv(NAME)] | $2" "$routines"; }

sessions=()
while IFS= read -r session; do
  count="$(job "$session" "$session_steps | length")"
  [ "$count" != 0 ] || continue
  if [ "$count" != 1 ]; then echo "FAIL $session: runs $count sessions in one job"; fail=1; continue; fi
  sessions+=("$session")
  role="$(job_text "$session" "$session_steps | .[0].with.role")"
  if [ "$(job_text "$session" '.timeout-minutes')" != 55 ]; then
    echo "FAIL $session: must be limited to 55 minutes"; fail=1
  fi
  [ -n "$(routines_of "$session")" ] || { echo "FAIL $session: belongs to no routine"; fail=1; }
  if [ ! -f "$KIT/policies/$role.yml" ]; then echo "FAIL $session: unknown role '$role'"; fail=1; continue; fi
  want="$(yq -o=json -I0 '.github | sort_keys(.)' "$KIT/policies/$role.yml")"
  have="$(job "$session" '.permissions | sort_keys(.)')"
  if [ "$want" = "$have" ]; then
    echo "ok   $session  $have"
  else
    echo "FAIL $session: job permissions $have != policy $want of $role"; fail=1
  fi
done < <(yq -r '.jobs | keys | .[]' "$workflow")

# Each routine calls known roles in the agreed order, each session after the one before it.
while IFS= read -r routine; do
  agreed="$(of_routine "$routine" '.roles | join(" ")')"
  for role in $agreed; do
    [ -f "$KIT/policies/$role.yml" ] || { echo "FAIL $routine: unknown role '$role'"; fail=1; }
  done
  called="" previous=""
  for session in ${sessions[@]+"${sessions[@]}"}; do
    grep -qxF -- "$routine" <<<"$(routines_of "$session")" || continue
    called+="${called:+ }$(job_text "$session" "$session_steps | .[0].with.role")"
    if [ -n "$previous" ] && ! grep -qxF -- "$previous" <<<"$(job_text "$session" '[.needs] | flatten | .[]')"; then
      echo "FAIL $session: must need $previous, the session before it in $routine"; fail=1
    fi
    if [ "$(of_routine "$routine" '.takes // ""')" != "" ] &&
       [ "$(job_text "$session" "$session_steps | .[0].with.number // \"\"")" = "" ]; then
      echo "FAIL $session: does not pass on the number $routine can be started for"; fail=1
    fi
    previous="$session"
  done
  if [ "$(of_routine "$routine" '.built')" = true ]; then
    if [ "$called" = "$agreed" ]; then echo "ok   $routine calls $agreed"; else
      echo "FAIL $routine: calls ${called:-no role}, agreed is $agreed"; fail=1
    fi
  elif [ -n "$called" ]; then
    echo "FAIL $routine: has sessions, but contracts/routines.yml says it is not built"; fail=1
  fi
done < <(yq -r '.routines | keys | .[]' "$routines")
if [ "$(yq -r '.routines | keys | sort | join(" ")' "$routines")" != "$(yq -r '.routines_enabled | sort | join(" ")' "$KIT/defaults.yml")" ]; then
  echo "FAIL defaults.yml routines_enabled must list every routine of contracts/routines.yml"; fail=1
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
