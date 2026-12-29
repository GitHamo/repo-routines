#!/usr/bin/env bash
# Waits until CI of pull request NUMBER has finished on its latest commit. Also after a failure: another
# check may still fail because of the change, and the implementer needs all failures in one round.
# No CI at all counts as finished. Decides nothing: scripts/ready-to-merge.sh does, and after the time
# limit (CI_WAIT_SECONDS, default 30 minutes, but never longer than the run has left) it finds CI still
# running. Needs KIT, DEADLINE and a GH_TOKEN with pull-requests, checks and statuses: read. Changes nothing.
set -euo pipefail
: "${KIT:?KIT is required}" "${NUMBER:?NUMBER is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

repo="$(config_get repo)"
limit="${CI_WAIT_SECONDS:-1800}"
left="$(minutes_left)"
left=$(((left - reserve_minutes) * 60))
if [ "$left" -lt "$limit" ]; then limit="$left"; fi
while true; do
  # One failed question is no reason to stop: the next one may be answered.
  if sha="$(gh api "repos/$repo/pulls/$NUMBER" --jq .head.sha)" && states="$(ci_states "$repo" "$sha")"; then
    found="$(grep -m 1 '^running ' <<<"$states" || true)"
    if [ -z "$found" ]; then echo "#$NUMBER: CI has finished, or there is none"; exit 0; fi
    found="still running: ${found#* }"
  else
    found="GitHub did not answer"
  fi
  if [ "$SECONDS" -ge "$limit" ]; then echo "::warning::Stopped waiting for CI of #$NUMBER: $found"; exit 0; fi
  sleep "${CI_POLL_SECONDS:-30}"
done
