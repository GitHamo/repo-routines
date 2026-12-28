#!/usr/bin/env bash
# The start of a resolve-issue run: cleans up after earlier runs that crashed, and finds the pull request to
# go on with. Whatever stopped such a run (an error, a lost machine, the Claude usage limit), only what it
# left on GitHub counts. A project runs one routine at a time, so what is unfinished now is abandoned.
#   1. An issue that a routine claimed, without a pull request since: scripts/release-crashed.sh.
#   2. The oldest open pull request of such a run that is not finished and does not wait for the owner.
# Writes the step outputs pr, issue (which it is for) and step; all empty = nothing to resume:
#   judge      its latest commit has no verdict, or one is missing and nothing rejected it
#   implement  it was rejected, and scripts/next-step.sh allows a further round
# Each resume leaves a comment with a marker (contracts/markers.md). When a pull request was resumed as often as
# contracts/routines.yml allows, at the same commit and step and since the owner's last comment, it gets
# labels.needs_decision instead, so that it does not hold up all other work.
# With NUMBER, the issue the owner gave: only its claim is looked at, and nothing is resumed. Also resumes
# nothing when the run has too little time left for a round.
# Needs KIT, DEADLINE and a GH_TOKEN with contents, checks and statuses: read, issues and pull-requests: write.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

given="${NUMBER:-}"
repo="$(config_get repo)"
export GH_REPO="$repo"
in_progress="$(config_get labels.in_progress)"
needs_decision="$(config_get labels.needs_decision)"
allowed="$(yq -r '.routines.resolve-issue.resumes' "$KIT/contracts/routines.yml" | tr -d '\r')"
left="$(minutes_left)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
report=""
add() { report+="- $1"$'\n'; }
finish() {
  [ -n "$report" ] || report="Nothing is left of earlier runs."$'\n'
  print_report "Unfinished work" "$report"
  out pr "${1:-}"
  out issue "${2:-}"
  out step "${3:-}"
  exit 0
}

# say PR STEP TEXT: a comment on pull request PR, with a marker for resuming it at STEP.
say() {
  gh pr comment "$1" --body-file - > /dev/null <<TEXT
$3

<!-- routine:resume-$2 item:pr#$1 rev:${sha:0:12} -->

---
_Automated by the $repo **resume** script_
TEXT
}

open_issues > "$work/issues.json"

claimed=""
if [ -n "$in_progress" ]; then
  claimed="$(jq -r --arg claimed "$in_progress" --arg human "$(config_get labels.ready_for_human)" --arg given "$given" '
    .[] | [.labels[].name | ascii_downcase] as $has
    | select(($has | index([$claimed | ascii_downcase])) and ($has | index([$human | ascii_downcase]) | not))
    | .number | select($given == "" or tostring == $given)' "$work/issues.json" | tr -d '\r' | sort -n)"
fi
if [ -n "$claimed" ]; then
  # Also merged and closed ones: an issue stays open when its pull request goes into another branch than
  # the default one, and what a human closed is no crash.
  gh pr list --state all --limit 1000 --json number,state,createdAt,body,headRefName,closingIssuesReferences > "$work/prs.json"
  prs_of_issues "$work/prs.json" > "$work/prs-of-issues.json"
fi
for issue in $claimed; do
  claim="$(claimed_at "$issue")"
  if [ -z "$claim" ]; then add "Issue #$issue is left alone: no routine claimed it."; continue; fi
  # An older pull request that is not open any more belongs to an earlier claim.
  pr="$(jq -r --arg issue "$issue" --arg claim "$claim" '
    [.[$issue] // [] | .[] | select(.state == "OPEN" or .createdAt >= $claim) | .number][0] // ""' "$work/prs-of-issues.json" | tr -d '\r')"
  [ -z "$pr" ] || continue
  released="$(NUMBER="$issue" bash "$KIT/scripts/release-crashed.sh")"
  add "$released."
done

[ -z "$given" ] || finish
if [ "$left" -lt "$round_minutes" ]; then
  add "No pull request is resumed: this run has $left minutes left, and a round needs $round_minutes."
  finish
fi

# One line per pull request on a branch that scripts/claim-issue.sh names: number, latest commit, its issue,
# and why it is left alone ("" = it is not). The claim on the issue shows that a routine made the branch.
answer="$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100")"
candidates="$(jq -r --slurpfile issues "$work/issues.json" --arg prefix "$(config_get branch_prefix)issue-" \
  --arg base "$(config_get base_branch)" --arg claimed "$in_progress" --arg question "$needs_decision" '
  def labelled($name): $name != "" and ([.labels[].name | ascii_downcase] | index([$name | ascii_downcase]) != null);
  .[] | select((.head.ref | startswith($prefix)) and .base.ref == $base and .head.repo.full_name == .base.repo.full_name)
  | ([.head.ref | ltrimstr($prefix) | scan("^([0-9]+)(?:-|$)")[0]][0] // empty) as $n
  | ([$issues[0][] | select((.number | tostring) == $n)][0]) as $issue
  | [.number, .head.sha, $n,
      (if .draft then "it is a draft"
       elif labelled($question) then "a question waits for the owner"
       elif $issue == null then "its issue #\($n) is not open"
       elif $issue | labelled($question) then "a question on its issue #\($n) waits for the owner"
       elif $claimed != "" and ($issue | labelled($claimed) | not) then "its issue #\($n) is not claimed"
       else "" end)] | @tsv' <<<"$answer" | tr -d '\r' | sort -n)"

while IFS=$'\t' read -r pr sha issue reason; do
  [ -n "$pr" ] || continue
  if [ -n "$reason" ]; then add "#$pr is left alone: $reason."; continue; fi
  tested="$(judged_last tester "$pr" "$sha")"
  reviewed="$(judged_last reviewer "$pr" "$sha")"
  step=judge
  if [ "$tested$reviewed" != falsefalse ]; then
    : > "$work/out"
    NUMBER="$pr" GITHUB_OUTPUT="$work/out" bash "$KIT/scripts/next-step.sh" < /dev/null
    case "$(sed -n 's/^step=//p' "$work/out")" in
      round) step=implement ;;
      ask) add "#$pr is left alone: it was rejected too often, and now waits for the owner."; continue ;;
      *) if [ "$tested$reviewed" = truetrue ]; then add "#$pr is left alone: no session can do more for it now."; continue; fi ;;
    esac
  fi
  if [ "$step" = judge ]; then lacking="verdict of both the tester and the reviewer"; else lacking="new commits"; fi
  # The times it was resumed like this, one line each.
  marks="$(marks_on_pr "resume-$step" "$pr")"
  resumed="$(awk -v rev="${sha:0:12}" '$2 == "owner" { print } $2 == "mark" && $3 == rev { print $1, $2, $1 }' <<<"$marks" | marks_since_owner)"
  count="$(grep -c . <<<"$resumed" || true)"
  if [ "$count" -ge "$allowed" ]; then
    # The label first: when the comment then fails, the pull request still waits for the owner.
    if [ -n "$needs_decision" ]; then gh pr edit "$pr" --add-label "$needs_decision" > /dev/null; fi
    say "$pr" "$step" "Runs resumed this pull request $count times, but it still has no $lacking. The cause is in the logs of those runs, for example an error or the Claude usage limit.

No run resumes it again on its own. How should it go on? A comment here by the owner starts the count again; then remove the label \`$needs_decision\`."
    add "#$pr is left alone: it was resumed $count times without result, and now waits for the owner."
    continue
  fi
  say "$pr" "$step" "An earlier run stopped before this pull request was finished. This run resumes it, because it has no $lacking yet (resume $((count + 1)) of $allowed)."
  add "Resuming #$pr for issue #$issue: $step."
  finish "$pr" "$issue" "$step"
done <<<"$candidates"
finish
