#!/usr/bin/env bash
# The start of a revise-pr run: finds the oldest open pull request that needs work, whoever made its branch.
# It needs work when the tester or the reviewer rejected its latest commit, when CI failed because of the change
# (scripts/next-step.sh decides both, and counts the round), when a comment by the owner has no answer (not one that
# only says "LGTM" or the like, nor one in a resolved thread), or when
# it has conflicts with the base branch.
# Left alone: drafts, pull requests into other branches, from release/*, hotfix/*, Dependabot, a fork or a
# protected branch (pr_rules in scripts/lib.sh; scripts/deliver.sh refuses the same), and those with
# labels.needs_decision, unless the owner commented after that label was set. The label is then removed.
# Writes the step output pr; empty = nothing to do. The comment on it says why it was taken, and has the marker that
# counts this run, as in scripts/resume.sh: when a pull request was taken as often as contracts/routines.yml
# allows, without new commits and since the owner's last comment, it gets labels.needs_decision instead.
# With NUMBER only that pull request, by the same rules. Takes nothing when the run has too little time for a round.
# Needs KIT, DEADLINE and a GH_TOKEN with contents, issues, checks and statuses: read, pull-requests: write.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

given="${NUMBER:-}"
repo="$(config_get repo)"
export GH_REPO="$repo"
base="$(config_get base_branch)"
needs_decision="$(config_get labels.needs_decision)"
allowed="$(yq -r '.routines.revise-pr.resumes' "$KIT/contracts/routines.yml" | tr -d '\r')"
left="$(minutes_left)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
report=""
add() { report+="- $1"$'\n'; }
finish() {
  [ -n "$report" ] || report="No open pull requests."$'\n'
  print_report "Pull requests that need work" "$report"
  out pr "${1:-}"
  exit 0
}

# Prints when labels.needs_decision was last set on pull request $1.
asked_at() {
  gh api --paginate "repos/$repo/issues/$1/events?per_page=100" --jq '.[] | select(.event == "labeled") | "\(.created_at) \(.label.name)"' |
    tr -d '\r' | LABEL="$needs_decision" awk '{ at = $1; sub(/^[^ ]+ /, "") } tolower($0) == tolower(ENVIRON["LABEL"]) { print at }' |
    LC_ALL=C sort | tail -n 1
}

if [ "$left" -lt "$round_minutes" ]; then
  add "No pull request is taken: this run has $left minutes left, and a round needs $round_minutes."
  finish
fi

if [ -n "$given" ]; then
  answer="$(gh api "repos/$repo/pulls/$given")" || { echo "::error::Cannot read pull request #$given. Is it the number of an issue?"; exit 1; }
else
  answer="$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100" | jq '.[]')"
fi
# One line per pull request: number, latest commit, has the label for a question, and why it is left alone.
candidates="$(jq -r --arg base "$base" --argjson protected "$(protected_branches)" --arg question "$needs_decision" "$pr_rules"'
  [.number, .head.sha,
    ($question != "" and any(.labels[]; (.name | ascii_downcase) == ($question | ascii_downcase))),
    no_push($base; $protected)] | @tsv' <<<"$answer" | tr -d '\r' | sort -n)"

while IFS=$'\t' read -r pr sha asked reason; do
  [ -n "$pr" ] || continue
  if [ -n "$reason" ]; then add "#$pr is left alone: $reason."; continue; fi
  open="$(unanswered_comments "$pr")"
  since=""
  if [ "$asked" = true ]; then
    since="$(asked_at "$pr")"
    if [ -z "$since" ] || [ "$(jq --arg since "$since" 'any(.[]; .at > $since)' <<<"$open")" != true ]; then
      add "#$pr is left alone: a question waits for the owner."
      continue
    fi
  fi

  # A plain "ok" needs no work, unless it answers the question.
  open="$(jq -c --arg since "$since" 'map(select((.plain | not) or ($since != "" and .at > $since)))' <<<"$open")"

  why=""
  : > "$work/out"
  NUMBER="$pr" GITHUB_OUTPUT="$work/out" bash "$KIT/scripts/next-step.sh" < /dev/null
  case "$(sed -n 's/^step=//p' "$work/out")" in
    round) why+="- Its latest commit was rejected, as the comment before this one says."$'\n' ;;
    ask) add "#$pr is left alone: it was rejected too often, and now waits for the owner."; continue ;;
  esac
  count="$(jq length <<<"$open")"
  if [ "$count" != 0 ]; then why+="- $count comment(s) by the owner have no answer."$'\n'; fi
  mergeable="$(mergeable_state "$pr")"
  if [ "${mergeable% *}" = false ]; then why+="- It has conflicts with \`$base\`."$'\n'; fi
  if [ -z "$why" ]; then
    unknown=""
    if [ "${mergeable% *}" = null ]; then unknown=", but GitHub does not say yet if it has conflicts"; fi
    add "#$pr needs no work$unknown."
    continue
  fi

  count="$(times_resumed implement "$pr" "$sha")"
  if [ "$count" -ge "$allowed" ]; then
    # The label first: when the comment then fails, the pull request still waits for the owner.
    if [ -n "$needs_decision" ]; then gh pr edit "$pr" --add-label "$needs_decision" > /dev/null; fi
    count_resume pick-pr implement "$pr" "$sha" "Runs worked on this pull request $count times without new commits, but it still needs work:

$why
How should it go on? A comment here by the owner starts the count again."
    add "#$pr is left alone: $count runs brought no new commits, and it now waits for the owner."
    continue
  fi
  count_resume pick-pr implement "$pr" "$sha" "This run works on this pull request (run $((count + 1)) of $allowed at this commit), because:

$why"
  # Last: until here the question stands, and the next run finds the same answer.
  if [ "$asked" = true ]; then gh pr edit "$pr" --remove-label "$needs_decision" > /dev/null; fi
  why="${why%$'\n'}"
  add "Taking #$pr:"$'\n'"  ${why//$'\n'/$'\n'  }"
  finish "$pr"
done <<<"$candidates"
finish
