#!/usr/bin/env bash
# Cleaner report: one table of every branch whose code is already in base_branch or one of
# protected_branches, whatever its prefix or age, with a link to delete it. Deletes nothing.
# Left out: those branches themselves, and any branch with ongoing work (an open PR, or commits
# that are in none of them).
# Needs: KIT, GH_TOKEN for gh, a full-history checkout. DISPLAY_REPORT=true also writes the run summary.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

cfg="$(routines_config)"
repo="$(yq -r '.repo' "$cfg")"
mapfile -t bases < <(yq -r '[.base_branch] + .protected_branches | unique | .[]' "$cfg")

git fetch --quiet --prune origin '+refs/heads/*:refs/remotes/origin/*'

# One line per PR from this repository (not forks): state, head branch, head commit, target, merge time.
prs="$(gh api --paginate "repos/$repo/pulls?state=all&per_page=100" --jq '
  .[] | select(.head.repo.full_name == .base.repo.full_name)
  | [.state, .head.ref, .head.sha, .base.ref, .merged_at // "-"] | @tsv')"

is_base() { local b; for b in "${bases[@]}"; do [ "$b" = "$1" ] && return 0; done; return 1; }

rows=""
while read -r sha branch; do
  if [ "$branch" = HEAD ] || is_base "$branch"; then continue; fi
  open=false; merged_at=""
  while IFS=$'\t' read -r state head head_sha target at; do
    [ "$head" = "$branch" ] || continue
    if [ "$state" = open ]; then open=true; fi
    # The branch has not moved since this PR was merged. Also covers squash and rebase merges.
    if [ "$at" != - ] && [ "$head_sha" = "$sha" ] && is_base "$target"; then merged_at="$at"; fi
  done <<<"$prs"
  [ "$open" = false ] || continue

  included=false
  if [ -n "$merged_at" ]; then included=true; fi
  for base in "${bases[@]}"; do
    git rev-parse --quiet --verify "refs/remotes/origin/$base" >/dev/null || continue
    if git merge-base --is-ancestor "$sha" "refs/remotes/origin/$base"; then included=true; fi
  done
  [ "$included" = true ] || continue
  rows+="${merged_at:--}"$'\t'"$branch"$'\n'
done < <(git for-each-ref --format='%(objectname) %(refname:lstrip=3)' refs/remotes/origin)

report="${RUNNER_TEMP:-/tmp}/merged-branches.md"
{
  echo "**Cleaner · $repo · $(date -u +%F)**"
  echo
  if [ -z "$rows" ]; then
    echo "No branches to delete."
  else
    echo "**Branches that can be deleted: $(grep -c . <<<"$rows")**"
    echo
    echo "| Branch | Merged | |"
    echo "|---|---|---|"
    while IFS=$'\t' read -r at branch; do
      merged="-"
      if [ "$at" != - ]; then merged="$(LC_ALL=C date -u -d "$at" '+%-d %b %Y')"; fi
      query="$(jq -rn --arg b "$branch" '$b | @uri')"
      echo "| \`$branch\` | $merged | [Delete](${GITHUB_SERVER_URL:-https://github.com}/$repo/branches/all?query=$query) |"
    done < <(printf '%s' "$rows" | sort)
  fi
} > "$report"

cat "$report"
if [ "${DISPLAY_REPORT:-}" = true ]; then cat "$report" >> "$GITHUB_STEP_SUMMARY"; fi
