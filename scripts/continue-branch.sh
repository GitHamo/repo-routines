#!/usr/bin/env bash
# Prepares the implementer's session for a further round on the pull request PR: switches to its branch,
# with the newest commits. The issue is claimed already.
# Writes the step output branch, which scripts/deliver.sh pushes later.
# Needs KIT, a checkout with all branches and a GH_TOKEN with pull-requests: read.
set -euo pipefail
: "${KIT:?KIT is required}" "${PR:?PR is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

branch="$(gh api "repos/$(config_get repo)/pulls/$PR" --jq .head.ref)"
git switch --quiet --no-track -C "$branch" "origin/$branch"
out branch "$branch"
echo "Going on with #$PR on the branch $branch"
