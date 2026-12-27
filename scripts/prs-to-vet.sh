#!/usr/bin/env bash
# Chooses the pull requests one judging session (ROLE: tester or reviewer) gets: open, not a draft,
# into the base branch, not from Dependabot, and without a verdict of this role on the latest commit.
# Oldest first, up to the limit. With NUMBER only that one, also when it has a verdict already.
# Writes the step outputs prs ("12@SHA 15@SHA") and count. Changes nothing. Needs KIT, GH_TOKEN.
set -euo pipefail
: "${KIT:?KIT is required}" "${ROLE:?ROLE is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

number="${NUMBER:-}"
repo="$(config_get repo)"
base="$(config_get base_branch)"
limit="$(yq -r '.limits.max_items' "$KIT/policies/$ROLE.yml")"
wanted="$(config_get limits.items_per_run)"
if [ -n "$wanted" ] && [ "$wanted" -lt "$limit" ]; then limit="$wanted"; fi

# One line per pull request: number, latest commit, and why it is left alone ("" = it is not).
describe() {
  jq -r --arg base "$base" '
    [.number, .head.sha,
      (if .state != "open" then "it is closed"
       elif .draft then "it is a draft"
       elif .base.ref != $base then "it does not go into \($base)"
       elif .user.login == "dependabot[bot]" then "it is from Dependabot"
       else "" end)] | @tsv' | tr -d '\r'
}

chosen=()
if [ -n "$number" ]; then
  answer="$(gh api "repos/$repo/pulls/$number")" || { echo "::error::Cannot read pull request #$number. Is it the number of an issue?"; exit 1; }
  IFS=$'\t' read -r _ sha reason < <(describe <<<"$answer")
  if [ -n "$reason" ]; then echo "::notice::#$number is left alone: $reason."; else chosen=("$number@$sha"); fi
else
  answer="$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100")"
  while IFS=$'\t' read -r pr sha reason; do
    [ -n "$pr" ] && [ -z "$reason" ] || continue
    [ "${#chosen[@]}" -lt "$limit" ] || break
    revisions="$(judged_revisions "$ROLE" "$pr")"
    is_revision "$sha" "$revisions" || chosen+=("$pr@$sha")
  done < <(jq '.[]' <<<"$answer" | describe | sort -n)
  [ "${#chosen[@]}" != 0 ] || echo "::notice::No open pull request waits for the $ROLE."
fi

out prs "${chosen[*]-}"
out count "${#chosen[@]}"
echo "The $ROLE gets: ${chosen[*]:-nothing}"
