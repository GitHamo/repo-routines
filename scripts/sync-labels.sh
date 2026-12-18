#!/usr/bin/env bash
# Creates the labels the routines use (contracts/labels.yml), named as in the project's config.
# A label whose kit name changed is renamed in place when only the old name exists, so issues
# keep it. Existing labels are otherwise left alone. Needs GH_TOKEN, GH_REPO, KIT.
set -euo pipefail
: "${KIT:?KIT must point at the repo-routines checkout}"
project="${PROJECT_CONFIG:-.routines/config.yml}"
merged="$(mktemp)"
trap 'rm -f "$merged"' EXIT
# shellcheck disable=SC2016
yq eval-all '. as $item ireduce ({}; . * $item)' "$KIT/defaults.yml" "$project" > "$merged"
existing="$(gh label list --limit 500 --json name --jq '.[].name')"
has() { grep -qixF -- "$1" <<<"$existing"; }

while IFS= read -r key; do
  name="$(KEY="$key" yq -r '.labels[strenv(KEY)]' "$merged")"
  old="$(KEY="$key" yq -r '.[strenv(KEY)].renamed_from // ""' "$KIT/contracts/labels.yml")"
  if has "$name"; then
    echo "exists   $name"
  elif [ -n "$old" ] && has "$old"; then
    gh label edit "$old" --name "$name"
    echo "renamed  $old -> $name"
  else
    color="$(KEY="$key" yq -r '.[strenv(KEY)].color' "$KIT/contracts/labels.yml")"
    desc="$(KEY="$key" yq -r '.[strenv(KEY)].description' "$KIT/contracts/labels.yml")"
    gh label create "$name" --color "$color" --description "$desc"
    echo "created  $name"
  fi
done < <(yq -r 'keys | .[]' "$KIT/contracts/labels.yml")
