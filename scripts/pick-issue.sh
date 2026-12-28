#!/usr/bin/env bash
# Picks the issue a run works on, always in the same order (scripts/rank-issues.jq), and reports the
# pick and why other ready issues were left out. With NUMBER, the issue the owner gave: only that one,
# at any size, or none when it cannot be worked on now.
# Picks nothing when the run has too little time left for a round (round_minutes in scripts/lib.sh).
# Writes the step output issue; empty = nothing to work on, which is no failure. Changes nothing.
# Fails when GitHub does not answer: a wrong pick is worse than none.
# Needs KIT, DEADLINE and a GH_TOKEN with issues: read and pull-requests: read.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

number="${NUMBER:-}"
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

gh api --paginate "repos/$repo/issues?state=open&per_page=100" | jq -s 'add // [] | map(select(.pull_request | not))' > "$work/issues.json"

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

# An open pull request is for an issue when GitHub links them, when its text says that it closes the
# issue (GitHub only links those into the default branch), or when a routine made its branch.
gh pr list --state open --limit 1000 --json number,body,headRefName,closingIssuesReferences > "$work/prs.json"

labels="$(yq -o=json -I0 '.labels' "$(routines_config)")"
result="$(jq -n --slurpfile issues "$work/issues.json" --slurpfile blockers "$work/blockers" --slurpfile parents "$work/parents" \
  --slurpfile prs "$work/prs.json" --arg repo "$repo" --arg prefix "$(config_get branch_prefix)" '
    ($repo | ascii_downcase) as $repo
    | {issues: $issues[0], parents: ($parents | unique),
       blockers: (reduce $blockers[] as $b ({}; .[$b.issue] += [$b | {id, url}])),
       pull_requests: (reduce ($prs[0] | sort_by(-.number))[] as $pr ({};
         reduce (
           ($pr.closingIssuesReferences[] | ("/\($repo)/issues/\(.number)" as $end | select(.url | ascii_downcase | endswith($end))) | .number | tostring),
           ($pr.body // "" | ascii_downcase
             | scan("\\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):?\\s+(\\S*?)(?:#|/issues/)(\\d+)\\b")
             | select(.[0] | IN("", $repo, "https://github.com/\($repo)")) | .[1]),
           ($pr.headRefName | select(startswith($prefix + "issue-")) | ltrimstr($prefix + "issue-") | scan("^\\d+"))
         ) as $n (.; .[$n] = $pr.number)))}' |
  jq --argjson labels "$labels" --arg given "$number" -f "$KIT/scripts/rank-issues.jq")"

from_result() { jq -r "$1" <<<"$result" | tr -d '\r'; }
issue="$(from_result '.candidates[0].number // ""')"
report="$(from_result '
  if .candidates != [] then "Picked #\(.candidates[0].number): \(.candidates[0].why)." else empty end,
  (.candidates[1:] | select(. != []) | "Next in line: " + (map("#\(.number)") | join(", ")) + "."),
  (.left_out | select(. != []) | "Left out:", (.[] | "- #\(.number): \(.reasons | join("; "))"))')"
if [ -n "$number" ]; then
  if [ -z "$issue$report" ]; then report="Left out:"$'\n'"- #$number: it is not an open issue"; fi
  [ -n "$issue" ] || echo "::warning::Nothing was done for the given issue #$number: $(sed -n 's/^- #[0-9]*: //p' <<<"$report")"
else
  [ -n "$issue" ] || { report="No issue can be picked."${report:+$'\n'$report}; echo "::notice::No issue can be picked; the run ends without changes."; }
  more="$(from_result '(.not_ready | select(. > 0) | "Open issues that are not ready: \(.)."),
    (.circles[] | "These issues block each other in a circle, so none can start: \(map("#\(.)") | join(", ")).")')"
  report+="${more:+$'\n'$more}"
fi

print_report "Next issue" "$report"$'\n'
out issue "$issue"
