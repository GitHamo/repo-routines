#!/usr/bin/env bash
# For public repositories: stops the run when someone from outside wrote something a session could read. Sessions run
# commands, and text in an issue or a comment can try to steer them, on a self-hosted machine with that machine's
# login. Trusted are the owner, members, collaborators and GitHub Apps (their logins end in [bot]).
# Reads issues and pull requests, open and closed, with their comments, and the reviews of open pull requests.
# Changes nothing. Needs KIT and a GH_TOKEN with issues and pull-requests: read.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

repo="$(config_get repo)"
# One line per item from outside: its address and its author. The account of a deleted user is outside too.
# shellcheck disable=SC2016  # $by belongs to jq
outside='.[] | (.user.login // "ghost") as $by
  | select((.author_association | IN("OWNER", "MEMBER", "COLLABORATOR") | not) and ($by | endswith("[bot]") | not))
  | "\(.html_url) by \($by)"'

# Each list on its own, so that one that cannot be read stops the run.
items="$(gh api --paginate "repos/$repo/issues?state=all&per_page=100" --jq "$outside")"
comments="$(gh api --paginate "repos/$repo/issues/comments?per_page=100" --jq "$outside")"
on_lines="$(gh api --paginate "repos/$repo/pulls/comments?per_page=100" --jq "$outside")"
open="$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100" --jq '.[].number')"
reviews=""
for pr in $open; do
  found="$(gh api --paginate "repos/$repo/pulls/$pr/reviews?per_page=100" --jq "$outside")"
  reviews+="$found"$'\n'
done

found="$(printf '%s\n' "$items" "$comments" "$on_lines" "$reviews" | tr -d '\r' | sed '/^$/d')"
if [ -n "$found" ]; then
  echo "$found"
  echo "::error::This repository is public, and people from outside wrote here: $(grep -c . <<<"$found") items, listed above. No session starts. Read them, delete them on GitHub, and limit who may write (README, \"Public repositories\")."
  exit 1
fi
echo "Public repository: nothing was written from outside."
