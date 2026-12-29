#!/usr/bin/env bash
# Prepares the implementer's session for the picked issue NUMBER: switches to a new work branch from the
# newest base branch, then claims the issue with the label labels.in_progress. A branch that an earlier
# run left on the remote is not touched; the new one gets another name.
# Writes the step output branch. scripts/deliver.sh pushes it later, or releases the claim.
# With PR, a run of revise-pr, there is nothing to claim: scripts/continue-branch.sh does the work.
# Needs KIT, a checkout with all branches and a GH_TOKEN with issues: write.
set -euo pipefail
if [ -n "${PR:-}" ]; then exec bash "${KIT:?KIT is required}/scripts/continue-branch.sh"; fi
: "${KIT:?KIT is required}" "${NUMBER:?NUMBER is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

GH_REPO="$(config_get repo)"
export GH_REPO
base="$(config_get base_branch)"
label="$(config_get labels.in_progress)"

name="$(config_get branch_prefix)issue-$NUMBER"
branch="$name"
for ((i = 2; ; i++)); do
  git show-ref --verify --quiet "refs/remotes/origin/$branch" || break
  branch="$name-$i"
done
git switch --quiet --no-track -C "$branch" "origin/$base"

# Last, so that a failure above leaves no claim behind.
[ -z "$label" ] || gh issue edit "$NUMBER" --add-label "$label" > /dev/null
out branch "$branch"
echo "Claimed #$NUMBER for the branch $branch"
