#!/usr/bin/env bash
# Prints why pull request NUMBER was rejected, for the implementer's next round: the newest comment or
# review of the tester, of the reviewer and of scripts/next-step.sh (which names failed CI) about the latest
# commit. Only what was written with the job's own token counts: anyone can write a marker.
# Fails when there is none. Needs KIT and a GH_TOKEN with pull-requests: read. Changes nothing.
set -euo pipefail
: "${KIT:?KIT is required}" "${NUMBER:?NUMBER is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

repo="$(config_get repo)"
sha="$(gh api "repos/$repo/pulls/$NUMBER" --jq .head.sha)"
written='.[] | select(.user.login == "github-actions[bot]") | {at: (.submitted_at // .created_at), body: (.body // "")}'
comments="$(gh api --paginate "repos/$repo/issues/$NUMBER/comments?per_page=100" --jq "$written")"
reviews="$(gh api --paginate "repos/$repo/pulls/$NUMBER/reviews?per_page=100" --jq "$written")"

found=false
for who in tester reviewer next-step; do
  body="$(jq -rs --arg sha "$sha" '
    map(select([.body | split("\n")[] | scan("'"$(marker_line "$who" "$NUMBER")"'")[0]] | any(.[]; . as $rev | $sha | startswith($rev))))
    | sort_by(.at) | last | .body // ""' <<<"$comments"$'\n'"$reviews" | tr -d '\r')"
  [ -n "$body" ] || continue
  found=true
  printf '### From %s\n\n%s\n\n' "$who" "$body"
done
[ "$found" = true ] || { echo "::error::#$NUMBER has no findings about its latest commit." >&2; exit 1; }
