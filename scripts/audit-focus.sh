#!/usr/bin/env bash
# Chooses the focus of an audit: the one after the focus of the last audit, in the order of auditor.focuses. The
# description of the label labels.source_auditor remembers it ("... Last focus: bugs"), because an audit
# without findings leaves no issue. You can change it there. The rest of the description is kept, cut when it gets too long.
# It is written before Claude starts, so an audit that ends early counts too: a focus that never ends in
# time cannot hold up the others. Writes the step output focus. Needs KIT, GH_TOKEN.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

known='["bugs", "code-smells", "architecture", "accessibility", "delivery"]'   # each is described in roles/auditor.md
focuses="$(yq -o=json -I0 '.auditor.focuses // []' "$(routines_config)" | tr -d '\r')"
jq -en --argjson f "$focuses" --argjson known "$known" '($f | type) == "array" and $f != [] and $f - $known == []' > /dev/null ||
  { echo "::error::auditor.focuses in .routines/config.yml must list one or more of $(jq -r 'join(", ")' <<<"$known" | tr -d '\r')."; exit 1; }

label="$(config_get labels.source_auditor)"
[ -n "$label" ] || { echo "::error::labels.source_auditor in .routines/config.yml needs a name: an audit finds its earlier issues and its last focus by that label."; exit 1; }

labels="$(gh label list --limit 1000 --json name,description)"
# GitHub allows 100 characters in a description.
next="$(jq -c --arg name "$label" --argjson focuses "$focuses" --arg default_text "$(yq -r '.source_auditor.description' "$KIT/contracts/labels.yml")" '
  .[] | select((.name | ascii_downcase) == ($name | ascii_downcase)) | (.description // "") as $text
  | ($text | capture("Last focus: (?<focus>[a-z-]+)\\s*$").focus) // "" | . as $last
  | $focuses[(($focuses | index($last)) // -1) + 1] // $focuses[0]
  | ". Last focus: \(.)" as $suffix
  | {focus: ., description: (($text | sub("\\.?\\s*(Last focus:.*)?$"; "") | if . == "" then $default_text else . end)[:100 - ($suffix | length)] + $suffix)}' <<<"$labels")"
[ -n "$next" ] || { echo "::error::This repository has no label '$label'. Create the labels first: gh workflow run routines.yml -f role=labels"; exit 1; }

focus="$(jq -r '.focus' <<<"$next" | tr -d '\r')"
gh label edit "$label" --description "$(jq -r '.description' <<<"$next" | tr -d '\r')"
out focus "$focus"
echo "::notice::Focus of this audit: $focus"
