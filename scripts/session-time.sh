#!/usr/bin/env bash
# Works out how long the session that starts now may take: LIMIT minutes (default 55), but never more than
# the run has left. The last minutes of a run (reserve_minutes in scripts/lib.sh) are kept for the scripts
# that push commits and decide.
# STARTS_ROUND=true: the session starts a round, which needs round_minutes. The job may have waited long
# for a machine since that was last checked. Writes the step output minutes; 0 = there is no time for a session.
# Needs KIT and DEADLINE.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

minutes="${LIMIT:-55}"
left="$(minutes_left)"
left=$((left - reserve_minutes))
if [ "$left" -lt "$minutes" ]; then minutes="$left"; fi
if [ "$minutes" -le 0 ] || { [ "${STARTS_ROUND:-}" = true ] && [ "$((left + reserve_minutes))" -lt "$round_minutes" ]; }; then
  minutes=0
  echo "::notice::This run has too little time left: the session does not start."
fi
out minutes "$minutes"
echo "This session may take $minutes minutes"
