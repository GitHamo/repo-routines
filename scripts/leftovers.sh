#!/usr/bin/env bash
# Findings an audit had no room for (limits.auditor_new_issues), kept for the next audit. They live in one closed
# issue with labels.source_auditor and the marker below: closed, so that no role works on it.
#   leftovers.sh read   prints them, or nothing
#   leftovers.sh save   replaces them with .routines-out/leftovers.md. Without that file the session ended early,
#                       and the old ones stay. An empty file means that nothing is left over.
# Needs KIT and a GH_TOKEN with issues: read (read) or write (save).
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

marker='<!-- routine:audit-leftovers -->'
start='<!-- leftovers -->'
file=.routines-out/leftovers.md
label="$(config_get labels.source_auditor)"
[ -n "$label" ] || { echo "::error::labels.source_auditor in .routines/config.yml needs a name."; exit 1; }

# The oldest one, should there ever be two.
found="$(gh issue list --state all --limit 1000 --label "$label" --json number,state,body |
  jq -c --arg m "$marker" 'map(select(.body // "" | contains($m))) | min_by(.number) // empty' | tr -d '\r')"

case "${1:-}" in
  read)
    [ -n "$found" ] || exit 0
    jq -r --arg s "$start" --arg m "$marker" '.body | gsub("\r"; "") | split($s)[1] // "" | split($m)[0]
      | sub("^\\s+"; "") | sub("\\s+$"; "") | select(. != "")' <<<"$found" | tr -d '\r' ;;
  save)
    if [ ! -f "$file" ]; then echo "The audit left no $file: the findings kept before stay."; exit 0; fi
    if [ -z "$found" ] && ! grep -q '[^[:space:]]' "$file"; then echo "Nothing is left over."; exit 0; fi
    body="$(mktemp)"
    trap 'rm -f "$body"' EXIT
    # GitHub takes 65536 characters. The markers must not come from the findings themselves.
    {
      echo "Findings that an audit had no room for. The next audit looks at them first. A script rewrites this text after"
      echo "every audit; delete a line to drop that finding. The issue is closed on purpose: nothing here is work yet."
      echo
      echo "$start"
      jq -Rrs --arg s "$start" --arg m "$marker" 'split($s) | join("") | split($m) | join("") | .[:60000]' "$file" | tr -d '\r'
      echo "$marker"
      printf '\n---\n_Automated by the %s script leftovers.sh_\n' "$(config_get repo)"
    } > "$body"
    if [ -n "$found" ]; then
      number="$(jq -r .number <<<"$found" | tr -d '\r')"
      state="$(jq -r .state <<<"$found" | tr -d '\r')"
      gh issue edit "$number" --body-file "$body"
    else
      url="$(gh issue create --title "Audit: findings without an issue yet" --label "$label" --body-file "$body")"
      number="${url##*/}" state=OPEN
    fi
    if [ "$state" = OPEN ]; then gh issue close "$number" --reason "not planned"; fi
    echo "Kept the findings that are left over in #$number." ;;
  *) echo "Usage: leftovers.sh read|save" >&2; exit 2 ;;
esac
