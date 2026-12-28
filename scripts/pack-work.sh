#!/usr/bin/env bash
# Hands over what an implementer session left, for the delivery job: the commits of BRANCH go into
# .routines-out/work.bundle, next to the texts the session wrote there. Runs in the session's checkout,
# also when the session failed or ran out of time. Pushes nothing: this job's token cannot.
# Writes the step output packed: true when there is anything to hand over. Needs KIT.
set -euo pipefail
: "${KIT:?KIT is required}" "${BRANCH:?BRANCH is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

base="$(config_get base_branch)"
mkdir -p .routines-out
rm -f .routines-out/work.bundle
ahead=0
if git show-ref --verify --quiet "refs/heads/$BRANCH"; then ahead="$(git rev-list --count "origin/$base..refs/heads/$BRANCH")"; fi
if [ "$ahead" != 0 ]; then
  git bundle create --quiet .routines-out/work.bundle "refs/heads/$BRANCH" --not "origin/$base"
fi
if [ -n "$(ls -A .routines-out)" ]; then out packed true; else out packed false; fi
echo "Handed over $ahead commit(s) of $BRANCH"
