#!/usr/bin/env bash
# Prepares the implementer's session for the pull request PR, in a further round or a run of revise-pr: switches to
# its branch, with the newest commits. An issue it may have is claimed already.
# That branch may be older than the project's routines config, or change it. So the config and the overrides
# of the branch the run started on are kept outside the checkout, and the next steps of the job use those.
# Writes the step outputs branch, which scripts/deliver.sh pushes later, and tip, the commit the session starts from.
# Needs KIT, a checkout with all branches and a GH_TOKEN with pull-requests: read.
set -euo pipefail
: "${KIT:?KIT is required}" "${PR:?PR is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

branch="$(gh api "repos/$(config_get repo)/pulls/$PR" --jq .head.ref)"
kept="${RUNNER_TEMP:-/tmp}/project-routines"
rm -rf "$kept"
mkdir -p "$kept/overrides"
cp .routines/config.yml "$kept/"
if [ -d .routines/overrides ]; then cp -R .routines/overrides/. "$kept/overrides/"; fi
{
  echo "PROJECT_CONFIG=$kept/config.yml"
  echo "PROJECT_OVERRIDES=$kept/overrides"
} >> "${GITHUB_ENV:-/dev/null}"
git switch --quiet --no-track -C "$branch" "origin/$branch"
out branch "$branch"
out tip "$(git rev-parse HEAD)"
echo "Going on with #$PR on the branch $branch"
