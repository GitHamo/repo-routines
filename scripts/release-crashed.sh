#!/usr/bin/env bash
# Releases the claim on issue NUMBER after a run that crashed: it claimed the issue, but ended without a pull
# request. Each crash leaves one comment with a marker (contracts/markers.md) that names the moment of the
# claim, so the same claim counts once. After as many crashes as contracts/routines.yml allows, counted since
# the owner's last comment, the issue gets labels.needs_decision.
# Leaves an issue alone that no routine claimed. Needs KIT and a GH_TOKEN with issues: write.
set -euo pipefail
: "${KIT:?KIT is required}" "${NUMBER:?NUMBER is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

repo="$(config_get repo)"
export GH_REPO="$repo"
allowed="$(yq -r '.routines.resolve-issue.crashes' "$KIT/contracts/routines.yml" | tr -d '\r')"
in_progress="$(config_get labels.in_progress)"
needs_decision="$(config_get labels.needs_decision)"

claim="$(claimed_at "$NUMBER")"
if [ -z "$claim" ]; then echo "No routine has a claim on #$NUMBER"; exit 0; fi

# One line per crash (the claim it ended) and per comment of the owner, oldest first.
# shellcheck disable=SC2016  # $at belongs to jq
events="$(gh api --paginate "repos/$repo/issues/$NUMBER/comments?per_page=100" --jq '.[] | .created_at as $at
  | if '"$by_owner"' then "\($at) owner"
    elif .user.login == "github-actions[bot]" then (.body // "") | split("\n")[]
      | scan("^\\s*<!-- *routine:release-crashed +item:issue#'"$NUMBER"' +rev:(\\S+) *-->\\s*$") | "\($at) crash \(.[0])"
    else empty end')"
crashes="$(printf '%s\n' "$events" | tr -d '\r' | LC_ALL=C sort |
  awk '$2 == "owner" { list = "" } $2 == "crash" { list = list $3 "\n" } END { printf "%s", list }' | sort -u)"
counted=true
if ! grep -qxF -- "$claim" <<<"$crashes"; then
  counted=false
  crashes+="${crashes:+$'\n'}$claim"
fi
count="$(wc -l <<<"$crashes" | tr -d ' ')"

next="A later run can pick it again."
if [ "$count" -ge "$allowed" ]; then
  next="No run picks it again on its own. How should it go on? A comment here by the owner starts the count again; then remove the label \`$needs_decision\`."
  # The label first: when something below fails, the issue is still not picked again.
  if [ -n "$needs_decision" ]; then gh issue edit "$NUMBER" --add-label "$needs_decision" > /dev/null; fi
fi
if [ "$counted" = false ]; then
  gh issue comment "$NUMBER" --body-file - > /dev/null <<TEXT
A run claimed this issue, but ended without a pull request. This was crash $count of $allowed. The cause is in the log of that run, for example an error or the Claude usage limit.

$next

<!-- routine:release-crashed item:issue#$NUMBER rev:$claim -->

---
_Automated by the $repo **release-crashed** script_
TEXT
fi
# Last: until here the claim stands, and the next run tries again without counting it twice.
gh issue edit "$NUMBER" --remove-label "$in_progress" > /dev/null
echo "Released the claim on #$NUMBER after crash $count of $allowed"
