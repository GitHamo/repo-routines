#!/usr/bin/env bash
# Finds the open issues that only group others: parents with an open sub-issue, and planning maps
# (labels.planning_map). Their sub-issues are the work, so the triager leaves them alone. A parent whose
# sub-issues are all closed is an issue like any other.
# Writes the step output issues ("3 5"). Changes nothing. Needs KIT and a GH_TOKEN with issues: read.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
open_issues > "$work/issues.json"
open_parents "$work/issues.json" > "$work/found"
jq -r --arg map "$(config_get labels.planning_map)" '.[]
  | select($map != "" and any(.labels[]; (.name | ascii_downcase) == ($map | ascii_downcase))) | .number' "$work/issues.json" | tr -d '\r' >> "$work/found"

found="$(sort -nu "$work/found" | paste -sd ' ' -)"
out issues "$found"
echo "Issues that only group others: ${found:-none}"
