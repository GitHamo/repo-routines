#!/usr/bin/env bash
# Implementer delivery. Claude only commits; this script, outside Claude's control, pushes the branch
# and opens the PR. Delivers nothing unless Claude wrote .routines-out/pr.md (its "done" signal).
# Pushes only a branch under branch_prefix, never forced, never the base branch.
# Needs: KIT, a checkout with credentials that can push, GH_TOKEN for gh.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

out_file=".routines-out/pr.md"
prefix="$(config_get branch_prefix)"
base="$(config_get base_branch)"
title_prefix="$(config_get pr_title_prefix)"
[ -n "$prefix" ] && [ -n "$base" ] || { echo "::error::branch_prefix and base_branch must be set"; exit 1; }

if [ ! -s "$out_file" ]; then
  echo "::notice::The implementer wrote no $out_file: nothing delivered."
  exit 0
fi

branch="$(git rev-parse --abbrev-ref HEAD)"
case "$branch" in
  HEAD | "$base") echo "::notice::On '$branch', not on a work branch: nothing delivered."; exit 0 ;;
  "$prefix"*) ;;
  *) echo "::error::Branch '$branch' does not start with '$prefix': refusing to push it."; exit 1 ;;
esac

git fetch --quiet origin "$base"
if git ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1; then
  git fetch --quiet origin "$branch"
  ahead="$(git rev-list --count "origin/$branch..HEAD")"
else
  ahead="$(git rev-list --count "origin/$base..HEAD")"
fi
if [ "$ahead" = 0 ]; then
  echo "::notice::No new commits on '$branch': nothing delivered."
  exit 0
fi

# No force: a rejected (non fast-forward) push fails the step.
git push origin "HEAD:refs/heads/$branch"
echo "Pushed $ahead commit(s) to $branch"

existing="$(gh pr list --head "$branch" --state open --json number --jq 'length')"
if [ "$existing" != 0 ]; then
  echo "A PR for $branch is already open; the new commits are on it."
  exit 0
fi

title="$(head -n 1 "$out_file" | sed -E 's/^#+ *//' | tr -d '\r')"
body="$(tail -n +2 "$out_file")"
[ -n "$title" ] || title="$branch"
case "$title" in "$title_prefix"*) ;; *) title="$title_prefix: $title" ;; esac
body_file="${RUNNER_TEMP:-/tmp}/routine-pr-body.md"
printf '%s\n' "$body" > "$body_file"
gh pr create --base "$base" --head "$branch" --title "$title" --body-file "$body_file"
