#!/usr/bin/env bash
# Prints the CI results of one pull request's head commit: status, conclusion, name, link. GitHub Actions
# reports check runs, other CI such as CircleCI often commit statuses; both are shown alike.
# `gh pr checks` also asks for workflow runs, which the job token may not read; this needs only
# `checks: read`, `statuses: read` and `pull-requests: read`. Read-only.
set -euo pipefail
pr="${1:-}"
[[ "$pr" =~ ^[0-9]+$ ]] || { echo "Usage: pr-checks.sh <pull request number>" >&2; exit 2; }
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
sha="$(gh api "repos/$repo/pulls/$pr" --jq .head.sha)"
echo "head $sha (check runs and commit statuses)"
gh api --paginate "repos/$repo/commits/$sha/check-runs?per_page=100" \
  --jq '.check_runs[] | [.status, (.conclusion // "-"), .name, .html_url] | @tsv'
gh api --paginate "repos/$repo/commits/$sha/status?per_page=100" \
  --jq '.statuses[] | (if .state == "pending" then ["in_progress", "-"] else ["completed", .state] end) + [.context, .target_url // "-"] | @tsv'
