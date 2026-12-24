#!/usr/bin/env bash
# Prints the CI check runs of one pull request's head commit: status, conclusion, name, link.
# `gh pr checks` also asks for commit statuses and workflow runs, which the job token may not read;
# this needs only `checks: read` and `pull-requests: read`. Read-only.
# Limit: CI that reports only through commit statuses (not GitHub Actions) is not shown.
set -euo pipefail
pr="${1:-}"
[[ "$pr" =~ ^[0-9]+$ ]] || { echo "Usage: pr-checks.sh <pull request number>" >&2; exit 2; }
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
sha="$(gh api "repos/$repo/pulls/$pr" --jq .head.sha)"
echo "head $sha (check runs only; commit statuses are not read)"
gh api --paginate "repos/$repo/commits/$sha/check-runs?per_page=100" \
  --jq '.check_runs[] | [.status, (.conclusion // "-"), .name, .html_url] | @tsv'
