#!/usr/bin/env bash
# Waits until CI of pull request NUMBER has finished on its latest commit, or something in it failed.
# No CI at all counts as finished. Decides nothing: scripts/ready-to-merge.sh does, and after the time
# limit (CI_WAIT_SECONDS, default 30 minutes) it finds CI still running.
# Needs KIT and a GH_TOKEN with pull-requests, checks and statuses: read. Changes nothing.
set -euo pipefail
: "${KIT:?KIT is required}" "${NUMBER:?NUMBER is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

repo="$(config_get repo)"
limit="${CI_WAIT_SECONDS:-1800}"
while true; do
  # One failed question is no reason to stop: the next one may be answered.
  if sha="$(gh api "repos/$repo/pulls/$NUMBER" --jq .head.sha)" && found="$(ci_problem "$repo" "$sha")"; then
    case "$found" in
      "CI has not finished"*) ;;
      *) echo "#$NUMBER: ${found:-CI is green, or there is none}"; exit 0 ;;
    esac
  else
    found="GitHub did not answer"
  fi
  if [ "$SECONDS" -ge "$limit" ]; then echo "::warning::Stopped waiting for CI of #$NUMBER: $found"; exit 0; fi
  sleep "${CI_POLL_SECONDS:-30}"
done
