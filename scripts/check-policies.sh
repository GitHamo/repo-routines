#!/usr/bin/env bash
# Checks that every role has a role file, a policy and a job in run-role.yml,
# and that each job's GitHub permissions equal the policy's `github:` section.
set -euo pipefail
KIT="${KIT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
workflow="$KIT/.github/workflows/run-role.yml"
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

  if [ "$(ROLE="$role" yq -r '.jobs | has(strenv(ROLE))' "$workflow")" != "true" ]; then
    echo "FAIL $role: no job in run-role.yml"; fail=1; continue
  fi
  want="$(yq -o=json -I0 '.github | sort_keys(.)' "$policy")"
  have="$(ROLE="$role" yq -o=json -I0 '.jobs[strenv(ROLE)].permissions | sort_keys(.)' "$workflow")"
  if [ "$want" = "$have" ]; then
    echo "ok   $role  $have"
  else
    echo "FAIL $role: job permissions $have != policy $want"; fail=1
  fi

  if ! grep -qE "(^|[| ])${role}([|)])" "$workflow"; then
    echo "FAIL $role: not accepted by the check-role job"; fail=1
  fi
done

exit "$fail"
