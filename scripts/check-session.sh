#!/usr/bin/env bash
# The last step of a session: fails when the session left out its work, so that such a run is not green.
#   - Claude had to run and did not. ACTION and OWN_LOGIN are the outcomes of the two steps that can start it.
#   - The tester or the reviewer gave no verdict, with its marker, on a pull request it got (PRS: "12@SHA 15@SHA").
# Needs KIT, ROLE, RUN_CLAUDE and a GH_TOKEN that can read issues and pull requests.
set -euo pipefail
: "${KIT:?KIT is required}" "${ROLE:?ROLE is required}" "${RUN_CLAUDE:?RUN_CLAUDE is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

judges=false
if [ "$ROLE" = tester ] || [ "$ROLE" = reviewer ]; then judges=true; fi
if [ "$RUN_CLAUDE" != true ]; then echo "This session needs no Claude."; exit 0; fi
if [ "$judges" = true ] && [ -z "${PRS:-}" ]; then echo "The $ROLE had no pull request to judge."; exit 0; fi

if [ "${ACTION:-}" != success ] && [ "${OWN_LOGIN:-}" != success ]; then
  echo "::error::Claude did not run in this session of the $ROLE, so nothing was done."
  exit 1
fi

missing=""
if [ "$judges" = true ]; then
  for pr in $PRS; do
    judged="$(judged_last "$ROLE" "${pr%@*}" "${pr#*@}")"
    [ "$judged" = true ] || missing+=" #${pr%@*}"
  done
fi
if [ -n "$missing" ]; then
  echo "::error::The $ROLE left no verdict with a valid marker for the commit it got on:$missing. It does not count as judged."
  exit 1
fi
echo "The session did its work."
