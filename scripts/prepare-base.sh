#!/usr/bin/env bash
# Decides if a run of resolve-issue tests the base branch before it picks an issue, and checks out the newest
# base branch for that. It does not when the owner gave the issue NUMBER, without a test command in the
# project's config, or when too little time would be left for a round.
# Writes the step outputs check: true or false, and minutes: how long the setup of the project may take, so that
# it cannot go on after the end of the run. Needs KIT, DEADLINE and a checkout with all branches.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

skip() { print_report "Base branch" "Not tested: $1."$'\n'; echo "::notice::The base branch is not tested: $1."; out check false; exit 0; }

[ -z "${NUMBER:-}" ] || skip "the run was started for issue #$NUMBER"
[ -n "$(config_get commands.test)$(config_get commands.test_js)" ] || skip "the project has no test command (commands.test or commands.test_js)"
minutes="$(base_minutes)"
[ "$minutes" -gt 0 ] || skip "this run has $(minutes_left) minutes left, and a round needs $round_minutes"

base="$(config_get base_branch)"
git switch --quiet --detach "origin/$base"
out check true
out minutes "$(($(minutes_left) - reserve_minutes))"
echo "Testing $base at $(git rev-parse --short=12 HEAD)"
