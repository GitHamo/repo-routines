#!/usr/bin/env bash
# Picks the issue a run works on, always in the same order (scripts/rank-issues.jq), and reports the
# pick and why other ready issues were left out. With NUMBER, the issue the owner gave: only that one,
# at any size, or none when it cannot be worked on now. With BUG, the bug about a broken base branch
# (scripts/report-base.sh): only that one, also without a size, but not at size L: the owner did not ask for it.
# Picks nothing when the run has too little time left for a round (round_minutes in scripts/lib.sh).
# Writes the step output issue; empty = nothing to work on, which is no failure. Changes nothing.
# Fails when GitHub does not answer: a wrong pick is worse than none.
# Needs KIT, DEADLINE and a GH_TOKEN with issues: read and pull-requests: read.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

number="${BUG:-${NUMBER:-}}"
repo="$(config_get repo)"
export GH_REPO="$repo"

left="$(minutes_left)"
if [ "$left" -lt "$round_minutes" ]; then
  echo "::notice::No issue is taken: this run has $left minutes left, and a round needs $round_minutes."
  out issue ""
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

open_issues > "$work/issues.json"

# issues_with SUMMARY TOTAL: the issues that have such links; the list already says so, which saves many questions.
issues_with() { jq -r --arg field "$1" --arg total "$2" '.[] | select((.[$field] // {})[$total] != 0) | .number' "$work/issues.json" | tr -d '\r'; }

blocked="$(issues_with issue_dependencies_summary total_blocked_by)"
for issue in $blocked; do
  gh api --paginate "repos/$repo/issues/$issue/dependencies/blocked_by?per_page=100" \
    --jq ".[] | select(.state == \"open\") | {issue: \"$issue\", id, url: .html_url}" >> "$work/blockers"
done
parents="$(issues_with sub_issues_summary total)"
for issue in $parents; do
  gh api --paginate "repos/$repo/issues/$issue/sub_issues?per_page=100" --jq ".[] | select(.state == \"open\") | $issue" >> "$work/parents"
done
touch "$work/blockers" "$work/parents"

list_prs open > "$work/prs.json"
prs_of_issues "$work/prs.json" > "$work/prs-of-issues.json"

labels="$(yq -o=json -I0 '.labels' "$(routines_config)")"
result="$(jq -n --slurpfile issues "$work/issues.json" --slurpfile blockers "$work/blockers" --slurpfile parents "$work/parents" \
  --slurpfile prs "$work/prs-of-issues.json" '
    {issues: $issues[0], parents: ($parents | unique),
     blockers: (reduce $blockers[] as $b ({}; .[$b.issue] += [$b | {id, url}])),
     pull_requests: ($prs[0] | map_values(.[0].number))}' |
  jq --argjson labels "$labels" --arg given "$number" --argjson large_too "$([ -n "${BUG:-}" ] && echo false || echo true)" -f "$KIT/scripts/rank-issues.jq")"

from_result() { jq -r "$1" <<<"$result" | tr -d '\r'; }
issue="$(from_result '.candidates[0].number // ""')"
report="$(from_result '
  if .candidates != [] then "Picked #\(.candidates[0].number): \(.candidates[0].why)." else empty end,
  (.candidates[1:] | select(. != []) | "Next in line: " + (map("#\(.number)") | join(", ")) + "."),
  (.left_out | select(. != []) | "Left out:", (.[] | "- #\(.number): \(.reasons | join("; "))"))')"
what="the given issue"
if [ -n "${BUG:-}" ]; then what="the bug about the broken base branch,"; fi
if [ -n "$number" ]; then
  if [ -z "$issue$report" ]; then report="Left out:"$'\n'"- #$number: it is not an open issue"; fi
  [ -n "$issue" ] || echo "::warning::Nothing was done for $what #$number: $(sed -n 's/^- #[0-9]*: //p' <<<"$report")"
else
  [ -n "$issue" ] || { report="No issue can be picked."${report:+$'\n'$report}; echo "::notice::No issue can be picked; the run ends without changes."; }
  more="$(from_result '(.not_ready | select(. > 0) | "Open issues that are not ready: \(.)."),
    (.circles[] | "These issues block each other in a circle, so none can start: \(map("#\(.)") | join(", ")).")')"
  report+="${more:+$'\n'$more}"
fi

print_report "Next issue" "$report"$'\n'
out issue "$issue"
