#!/usr/bin/env bash
# Shared helpers. Source this file; do not run it.
# Needs mikefarah yq v4 (preinstalled on GitHub's ubuntu runners).

: "${KIT:?KIT must point at the repo-routines checkout}"

# Merged config written by read-config.sh. Falls back to merging on the fly.
routines_config() {
  if [ -n "${ROUTINES_CONFIG:-}" ] && [ -f "$ROUTINES_CONFIG" ]; then
    printf '%s\n' "$ROUTINES_CONFIG"
    return
  fi
  local project="${PROJECT_CONFIG:-.routines/config.yml}"
  local merged="${RUNNER_TEMP:-/tmp}/routines-config.yml"
  # shellcheck disable=SC2016
  yq eval-all '. as $item ireduce ({}; . * $item)' "$KIT/defaults.yml" "$project" > "$merged"
  if [ -z "$(yq -r '.repo' "$merged")" ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then
    REPO="$GITHUB_REPOSITORY" yq -i '.repo = strenv(REPO)' "$merged"
  fi
  printf '%s\n' "$merged"
}

# Writes a step output: out NAME VALUE.
out() { printf '%s=%s\n' "$1" "$2" >> "${GITHUB_OUTPUT:-/dev/stdout}"; }

# Prints the report of a kit script, and shows it on the run summary when the project wants that:
# print_report TITLE TEXT.
print_report() {
  printf '%s' "$2"
  if [ "$(config_get report.step_summary)" = true ]; then
    { echo "**$1 · $(config_get repo)**"; echo; printf '%s' "$2"; } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  fi
}

# Time limits of a run, in minutes: without a time window, for a new round to start, and kept back
# from every session and wait so that scripts can still deliver and decide.
# shellcheck disable=SC2034  # used by the scripts that source this file
run_minutes=150 round_minutes=25 reserve_minutes=5

# The time in seconds since 1970. ROUTINES_NOW fixes it for the self-test.
now() { echo "${ROUTINES_NOW:-$(date +%s)}"; }

# Whole minutes until DEADLINE (seconds since 1970), which start-run.sh set for the run. May be negative.
minutes_left() {
  [[ "${DEADLINE:-}" =~ ^[0-9]+$ ]] || { echo "::error::DEADLINE is required: when must this run end?" >&2; return 1; }
  echo $(((DEADLINE - $(now)) / 60))
}

# Where scripts/test-base.sh leaves what failed for scripts/report-base.sh, in the same job.
# shellcheck disable=SC2034  # used by the scripts that source this file
base_failures="${RUNNER_TEMP:-/tmp}/base-branch"

# How many minutes the tests of the base branch may take: up to 30, but what a round needs is kept. May be negative.
base_minutes() {
  local left
  left="$(minutes_left)" || return 1
  left=$((left - round_minutes))
  echo $((left < 30 ? left : 30))
}

# Value of a dotted config path, or empty.
config_get() {
  local key="$1" cfg
  cfg="$(routines_config)"
  KEY="$key" yq -r 'eval("." + strenv(KEY)) // "" | select(tag != "!!map" and tag != "!!seq")' "$cfg" 2>/dev/null || true
}

# Replace {{dotted.keys}} with config values. Reads stdin.
#   render strict  -> exit 3 if any placeholder is empty
#   render lenient -> empty placeholders become "(not configured)"
render() {
  local mode="$1" text key value
  text="$(cat)"
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    value="$(config_get "$key")"
    if [ -z "$value" ]; then
      [ "$mode" = strict ] && return 3
      value="(not configured)"
    fi
    text="${text//"{{$key}}"/"$value"}"
  done < <(grep -oE '\{\{[a-z_][a-z0-9_.]*\}\}' <<<"$text" | sort -u | tr -d '{}')
  printf '%s\n' "$text"
}

# Role names of earlier kit versions, and what they are called now.
renamed_roles='reviewer-scan auditor
tester-issues triager
tester-prs tester
reviewer-prs reviewer
fixer implementer'

# The line that marks work of role or script $1 on pull request $2 (contracts/markers.md), as a regular
# expression to put between the quotes of a jq string. It captures the revision; earlier role names count.
marker_line() {
  local names="$1" old new
  while read -r old new; do
    if [ "$new" = "$1" ]; then names+="|$old"; fi
  done <<<"$renamed_roles"
  printf '%s' '^\\s*<!-- *routine:(?:'"$names"') +item:pr#'"$2"' +rev:([0-9a-f]{12,40}) *-->\\s*$'
}

# jq: a comment or review with text by the owner. In an organization, any member of it counts as the owner.
# shellcheck disable=SC2034  # used by the scripts that source this file
by_owner='(.author_association | IN("OWNER", "MEMBER")) and (.user.login != "github-actions[bot]") and (.body // "") != ""'

# Reads lines "TIME owner" and "TIME mark VALUE" in any order. Prints the different values since the owner's
# last comment, sorted.
marks_since_owner() {
  tr -d '\r' | LC_ALL=C sort |
    awk '$2 == "owner" { list = "" } $2 == "mark" { list = list $3 "\n" } END { printf "%s", list }' | sort -u
}

# Prints lines for marks_since_owner about pull request $2: each comment, review text or comment on a line by
# the owner, and each marker of script $1 with the first 12 characters of its revision. Needs gh.
marks_on_pr() {
  local repo filter
  repo="$(config_get repo)"
  # shellcheck disable=SC2016  # $at belongs to jq
  filter='.[] | (.submitted_at // .created_at) as $at
    | if '"$by_owner"' then "\($at) owner"
      elif .user.login == "github-actions[bot]" then (.body // "") | split("\n")[]
        | scan("'"$(marker_line "$1" "$2")"'") | "\($at) mark \(.[0][:12])"
      else empty end'
  gh api --paginate "repos/$repo/issues/$2/comments?per_page=100" --jq "$filter" || return 1
  gh api --paginate "repos/$repo/pulls/$2/reviews?per_page=100" --jq "$filter" || return 1
  gh api --paginate "repos/$repo/pulls/$2/comments?per_page=100" --jq "$filter" || return 1
}

# Prints all open issues as one JSON list, without the pull requests that GitHub lists among them. Needs gh.
open_issues() {
  gh api --paginate "repos/$(config_get repo)/issues?state=open&per_page=100" | jq -s 'add // [] | map(select(.pull_request | not))'
}

# Prints when a routine claimed issue $1 (labels.in_progress), as GitHub writes it. Prints nothing when the
# issue has no claim, or when someone else set the label last. Needs gh.
claimed_at() {
  local repo label issue events
  repo="$(config_get repo)"
  label="$(config_get labels.in_progress)"
  [ -n "$label" ] || return 0
  issue="$(gh api "repos/$repo/issues/$1")" || return 1
  events="$(gh api --paginate "repos/$repo/issues/$1/events?per_page=100")" || return 1
  jq -rs --arg label "$label" --argjson issue "$issue" '
    def is_claim: .name // "" | ascii_downcase == ($label | ascii_downcase);
    if any($issue.labels[]; is_claim) then
      add // [] | map(select(.event == "labeled" and (.label | is_claim))) | sort_by(.created_at) | last
      | select(.actor.login? == "github-actions[bot]") | .created_at
    else empty end' <<<"$events" | tr -d '\r'
}

# Prints the newest pull requests in state $1 (open, closed, merged or all) as prs_of_issues reads them. Needs gh.
list_prs() { gh pr list --state "$1" --limit 1000 --json number,state,createdAt,body,headRefName,closingIssuesReferences; }

# Reads pull requests from file $1 (as list_prs prints them)
# and prints which issues they are for, as JSON: { "ISSUE": [pull requests, oldest first] }. One is for an
# issue when GitHub links them, when its text says that it closes the issue (GitHub only links those into the
# default branch), or when a routine made its branch.
prs_of_issues() {
  jq --arg repo "$(config_get repo)" --arg prefix "$(config_get branch_prefix)issue-" '
    ($repo | ascii_downcase) as $repo
    | reduce (sort_by(.number))[] as $pr ({};
        reduce ([
          ($pr.closingIssuesReferences[] | ("/\($repo)/issues/\(.number)" as $end | select(.url | ascii_downcase | endswith($end))) | .number | tostring),
          ($pr.body // "" | ascii_downcase
            | scan("\\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):?\\s+(\\S*?)(?:#|/issues/)(\\d+)\\b")
            | select(.[0] | IN("", $repo, "https://github.com/\($repo)")) | .[1]),
          ($pr.headRefName | select(startswith($prefix)) | ltrimstr($prefix) | scan("^\\d+"))
        ] | unique[]) as $n (.; .[$n] += [$pr]))' "$1"
}

# Did role $1 judge commit $3 of pull request $2 last? Prints true or false, from the newest marker in
# its comments and reviews (contracts/markers.md): the verdict labels say what that judgement was.
# Anyone can write a marker, so only those written with the job's own token count. Needs gh.
judged_last() {
  local role="$1" pr="$2" sha="$3" repo filter comments reviews revision
  repo="$(config_get repo)"
  # One line per marker: when it was written, and its revision.
  # shellcheck disable=SC2016  # $at belongs to jq
  filter='.[] | select(.user.login == "github-actions[bot]") | (.submitted_at // .created_at) as $at
    | (.body // "") | split("\n")[]
    | scan("'"$(marker_line "$role" "$pr")"'") | "\($at) \(.[0])"'
  comments="$(gh api --paginate "repos/$repo/issues/$pr/comments?per_page=100" --jq "$filter")" || return 1
  reviews="$(gh api --paginate "repos/$repo/pulls/$pr/reviews?per_page=100" --jq "$filter")" || return 1
  revision="$(printf '%s\n' "$comments" "$reviews" | LC_ALL=C sort | tail -n 1 | cut -d ' ' -f 2)"
  if [ -n "$revision" ] && [[ "$sha" == "$revision"* ]]; then echo true; else echo false; fi
}

# Prints every check of commit $2 in repository $1 as "STATE NAME"; STATE is running, green or failed. Each
# call says itself that a failure must not pass as "nothing wrong", also where `set -e` does not apply. Needs gh.
ci_states() {
  local repo="$1" sha="$2" runs suites statuses
  # jq: the state of a check run or suite
  local state='(if .status != "completed" then "running"
    elif .conclusion == "success" or .conclusion == "neutral" or .conclusion == "skipped" then "green" else "failed" end)'
  runs="$(gh api --paginate "repos/$repo/commits/$sha/check-runs?per_page=100" --jq ".check_runs[] | $state + \" \" + .name")" || return 1
  # A workflow that waits for a runner or for approval has a suite but no check runs yet. Other apps
  # leave suites behind that never start, so only those of GitHub Actions count.
  suites="$(gh api --paginate "repos/$repo/commits/$sha/check-suites?per_page=100" \
    --jq ".check_suites[] | select(.app.slug == \"github-actions\") | $state + \" workflow\"")" || return 1
  statuses="$(gh api --paginate "repos/$repo/commits/$sha/status?per_page=100" \
    --jq '.statuses[] | (if .state == "success" then "green" elif .state == "pending" then "running" else "failed" end) + " " + .context')" || return 1
  printf '%s\n' "$runs" "$suites" "$statuses" | sed '/^$/d'
}

# Prints why CI of commit $2 in repository $1 is not green: "CI did not succeed: NAME", or "CI has not
# finished: NAME" when nothing failed yet. Prints nothing when it is green or there is no CI. Needs gh.
ci_problem() {
  local all line
  all="$(ci_states "$1" "$2")" || return 1
  if line="$(grep -m 1 "^failed " <<<"$all")"; then echo "CI did not succeed: ${line#* }"
  elif line="$(grep -m 1 "^running " <<<"$all")"; then echo "CI has not finished: ${line#* }"; fi
}

# Prints the names of the checks that failed on commit $2 of repository $1, sorted. Unlike ci_problem it
# leaves out what was cancelled or could not start: that says nothing about the code. Needs gh.
ci_failures() {
  local repo="$1" sha="$2" runs statuses
  runs="$(gh api --paginate "repos/$repo/commits/$sha/check-runs?per_page=100" \
    --jq '.check_runs[] | select(.conclusion == "failure" or .conclusion == "timed_out") | .name')" || return 1
  statuses="$(gh api --paginate "repos/$repo/commits/$sha/status?per_page=100" \
    --jq '.statuses[] | select(.state == "failure") | .context')" || return 1
  printf '%s\n' "$runs" "$statuses" | sed '/^$/d' | LC_ALL=C sort -u
}

# Stops when a config (merged file $1) or an override file uses a name from an earlier kit version.
# Such a setting would be ignored silently, so say what replaces it.
refuse_old_names() {
  local cfg="$1" found="" old new
  while read -r old new; do
    if [ -f ".routines/overrides/$old.md" ] ||
       [ "$(NAME="$old" yq -r '.models // {} | has(strenv(NAME))' "$cfg")" = true ]; then
      found+=" $old -> $new;"
    fi
  done <<<"$renamed_roles"
  while read -r old new; do
    if [ "$(NAME="$old" yq -r 'eval("." + strenv(NAME)) != null' "$cfg")" = true ]; then
      found+=" $old -> $new;"
    fi
  done <<'NAMES'
roles_enabled routines_enabled, which lists routines such as triage-issues, not roles
labels.verified labels.ready
labels.todo labels.shortlist, or labels.ready if that label means that triage is finished
labels.human labels.needs_decision for questions to you, labels.ready_for_human for work a human does
limits.todo_wip nothing: remove it, the planner no longer fills a queue
NAMES
  [ -n "$found" ] || return 0
  echo "::error::Names changed in the kit. Update .routines/config.yml (models, labels, limits, routines_enabled) and .routines/overrides/:$found"
  return 1
}
