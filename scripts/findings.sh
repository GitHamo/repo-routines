#!/usr/bin/env bash
# Prints why pull request NUMBER needs work, for the implementer's session: the newest comment or review of the
# tester, of the reviewer, of scripts/next-step.sh (which names failed CI) and of the script that took the pull
# request about the latest commit; if it has conflicts now; then the owner's comments without an answer. Only what
# was written with the job's own token counts as a finding: anyone can write a marker.
# Fails when there is nothing. Needs KIT and a GH_TOKEN with pull-requests: read. Changes nothing.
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
for who in tester reviewer next-step resume-implement; do
  body="$(jq -rs --arg sha "$sha" '
    map(select([.body | split("\n")[] | scan("'"$(marker_line "$who" "$NUMBER")"'")[0]] | any(.[]; . as $rev | $sha | startswith($rev))))
    | sort_by(.at) | last | .body // ""' <<<"$comments"$'\n'"$reviews" | tr -d '\r')"
  [ -n "$body" ] || continue
  found=true
  printf '### From %s\n\n%s\n\n' "$who" "$body"
done
mergeable="$(mergeable_state "$NUMBER")"
if [ "${mergeable% *}" = false ]; then
  found=true
  # shellcheck disable=SC2016  # the backquotes are Markdown
  printf '### Conflicts\n\nIt has conflicts with `%s`. Your role says how to solve them.\n\n' "$(config_get base_branch)"
fi

# Quoted, so that no heading in a comment looks like one of this prompt.
open="$(unanswered_comments "$NUMBER" | jq -r '.[]
  | "#### \(.key) (\(.at)\(if .path != "" then ", on a line of \(.path)" else "" end))\n\n\(.body | gsub("\r"; "") | split("\n") | map("> " + .) | join("\n"))\n"' | tr -d '\r')"
if [ -n "$open" ]; then
  found=true
  # shellcheck disable=SC2016  # the backquotes are Markdown
  printf '### Comments of the owner without an answer\n\nEach needs a file `.routines-out/replies/<name>.md` with your answer, or with only `no reply` when it needs none; the name is in its heading.\n\n%s\n' "$open"
fi
[ "$found" = true ] || { echo "::error::#$NUMBER has no findings about its latest commit, and no comment of the owner without an answer." >&2; exit 1; }
