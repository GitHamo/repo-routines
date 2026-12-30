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
  # scripts/continue-branch.sh sets both when another branch is checked out than the one the run started on.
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
# Not what a routine of v3 wrote with the owner's token (ROUTINES_GH_TOKEN): that has a marker.
# shellcheck disable=SC2034  # used by the scripts that source this file
by_owner='(.author_association | IN("OWNER", "MEMBER")) and (.user.login != "github-actions[bot]") and (.body // "") != ""
  and ((.body // "") | test("(^|\\n)\\s*<!-- *routine:") | not)'

# jq: why a pull request (as the REST API gives it) is left alone, or "". left_alone holds for every role;
# no_push also for pushing to its branch. $base is base_branch, $protected the list protected_branches.
# shellcheck disable=SC2016,SC2034  # used by the scripts that source this file; $names belong to jq
pr_rules='
  def left_alone($base):
    if .state != "open" then "it is closed"
    elif .draft then "it is a draft"
    elif .base.ref != $base then "it does not go into \($base)"
    elif .user.login == "dependabot[bot]" then "it is from Dependabot"
    elif .head.repo.full_name != .base.repo.full_name then "it is from a fork"
    else "" end;
  def no_push($base; $protected):
    left_alone($base) as $reason | (.head.ref | ascii_downcase) as $branch
    | if $reason != "" then $reason
      elif $branch | startswith("dependabot/") then "it is from Dependabot"
      elif $branch | startswith("release/") or startswith("hotfix/") then "it is from a release or hotfix branch"
      elif .head.ref == $base or (.head.ref | IN($protected[])) then "its branch is protected"
      else "" end;'

# Prints protected_branches as a JSON list.
protected_branches() { yq -o=json -I0 '.protected_branches // []' "$(routines_config)" | tr -d '\r'; }

# Prints the comments of the owner on pull request $1 that have no answer yet, oldest first, as a JSON list of
# {key, at, body, path, thread, plain}: comments, reviews with text and comments on a line. scripts/deliver.sh writes
# the markers that name the key (contracts/markers.md), also for a comment that needs no reply. thread: where an
# answer to a comment on a line goes. plain: it only says something like "LGTM" or "thanks", so it needs no reply.
# Comments in a resolved thread are left out, and those from before an answer by the fixer of v3, whose marker
# does not name the comment. Needs gh.
unanswered_comments() {
  local repo found="" kind path open resolved=""
  repo="$(config_get repo)"
  while read -r kind path; do
    found+="$(gh api --paginate "repos/$repo/$path?per_page=100" --jq '.[] | {key: "'"$kind"'-\(.id)",
      at: (.submitted_at // .created_at), body: (.body // ""), path: (.path // ""), thread: (.in_reply_to_id // .id),
      owner: ('"$by_owner"'), bot: (.user.login == "github-actions[bot]"),
      trusted: (.user.login == "github-actions[bot]" or (.author_association | IN("OWNER", "MEMBER")))}')"$'\n' || return 1
  done <<PATHS
comment issues/$1/comments
review pulls/$1/reviews
line pulls/$1/comments
PATHS
  open="$(jq -cs '[.[] | select(.bot) | .body | split("\n")[]
      | scan("^\\s*<!-- *routine:answer +item:pr#'"$1"' +rev:([a-z]+-[0-9]+) *-->\\s*$")[0]] as $answered
    | ([.[] | select(.trusted and any(.body | split("\n")[]; test("^\\s*<!-- *routine:fixer +item:pr#'"$1"' +rev:"))) | .at] | max // "") as $v3_answer
    | map(select(.owner and .at > $v3_answer and (.key | IN($answered[]) | not)) | del(.owner, .bot, .trusted)
        | .plain = (.body | test("^\\s*((lgtm|looks good( to me)?|thanks?( you)?|thx|ok(ay)?|nice( work)?|great( work)?|good( job| work)?|perfect|approved|:\\+1:|:tada:|\\x{1F44D}|\\x{1F389})[\\s.,!]*)+$"; "i")))
    | sort_by(.at)' <<<"$found")" || return 1
  if jq -e 'any(.[]; .key | startswith("line-"))' <<<"$open" > /dev/null; then
    # Only GraphQL knows which threads are resolved.
    # shellcheck disable=SC2016  # $endCursor belongs to GraphQL
    resolved="$(gh api graphql --paginate --raw-field query='query($endCursor: String) { repository(owner: "'"${repo%/*}"'", name: "'"${repo#*/}"'") {
      pullRequest(number: '"$1"') { reviewThreads(first: 100, after: $endCursor) { pageInfo { hasNextPage endCursor }
        nodes { isResolved comments(first: 1) { nodes { databaseId } } } } } } }' \
      --jq '.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved) | .comments.nodes[].databaseId')" || return 1
  fi
  jq -c --arg resolved "$resolved" '($resolved | [scan("[0-9]+") | tonumber]) as $ids
    | map(select((.key | startswith("line-") | not) or (.thread | IN($ids[]) | not)))' <<<"$open"
}

# Prints how often runs resumed pull request $2 at step $1 (judge or implement) and at commit $3, since the
# owner's last comment. Needs gh.
times_resumed() {
  local marks
  marks="$(marks_on_pr "resume-$1" "$2")" || return 1
  # Each marker has the same commit, so its time tells them apart.
  awk -v rev="${3:0:12}" '$2 == "owner" { print } $2 == "mark" && $3 == rev { print $1, $2, $1 }' <<<"$marks" |
    marks_since_owner | { grep -c . || true; }
}

# count_resume SCRIPT STEP PR SHA TEXT: SCRIPT comments on the pull request, with the marker times_resumed counts. Needs gh.
count_resume() {
  gh pr comment "$3" --body-file - > /dev/null <<TEXT
$5

<!-- routine:resume-$2 item:pr#$3 rev:${4:0:12} -->

---
_Automated by the $(config_get repo) **$1** script_
TEXT
}

# Prints "MERGEABLE SHA" of pull request $1: true, false (it has conflicts) or null (GitHub does not say). Needs gh.
mergeable_state() {
  local repo answer
  repo="$(config_get repo)"
  # GitHub works this out after the first question, so ask again.
  for _ in 1 2 3 4 5; do
    answer="$(gh api "repos/$repo/pulls/$1" --jq '"\(.mergeable) \(.head.sha)"')" || return 1
    [[ "$answer" == null* ]] || break
    sleep "${MERGEABLE_WAIT:-5}"
  done
  echo "$answer"
}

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

# Prints the numbers of the issues in file $1 (from open_issues) that have an open sub-issue. The list already
# says which ones have sub-issues, which saves many questions. Needs gh.
open_parents() {
  local repo issue parents state
  repo="$(config_get repo)"
  parents="$(jq -r '.[] | select((.sub_issues_summary // {}).total != 0) | .number' "$1" | tr -d '\r')" || return 1
  for issue in $parents; do
    state="$(gh api --paginate "repos/$repo/issues/$issue/sub_issues?per_page=100" --jq '.[].state')" || return 1
    if grep -qx open <<<"$state"; then echo "$issue"; fi
  done
}

# Prints a line "NUMBER COMMENT HANDLED" for each issue in file $1 (from open_issues) that the owner postponed: the
# planner's comment that says so, and whether scripts/fill-todo.sh dealt with it (true or false). With $2, only issues
# with that label. The planner's "Postponed:" or "Continued:" only counts when a comment of the owner came after the one
# before it; the last one that counts decides. Needs gh.
postponed_issues() {
  local repo issue issues comments
  repo="$(config_get repo)"
  issues="$(jq -r --arg only "${2:-}" '.[] | select(.comments != 0)
    | select($only == "" or any(.labels[]; (.name | ascii_downcase) == ($only | ascii_downcase))) | .number' "$1" | tr -d '\r')" || return 1
  for issue in $issues; do
    comments="$(gh api --paginate "repos/$repo/issues/$issue/comments?per_page=100")" || return 1
    jq -rs --arg n "$issue" '
      reduce (add // [] | sort_by(.created_at)[]) as $c ({owner: false, last: null};
        ($c.body // "") as $body
        | if $c | '"$by_owner"' then .owner = true
          elif .owner and $c.user.login == "github-actions[bot]" and ($body | test("^\\s*(Postponed|Continued):"))
            and ($body | test("<!-- *routine:planner +item:issue#\($n) "))
          then {owner: false, last: {id: $c.id, postponed: ($body | test("^\\s*Postponed:")),
            handled: ($body | test("<!-- *routine:fill-todo +item:issue#\($n) "))}}
          else . end)
      | .last | select(. != null and .postponed) | "\($n) \(.id) \(.handled)"' <<<"$comments" | tr -d '\r' || return 1
  done
}

# Ranks the open issues in $1/issues.json (from open_issues) with scripts/rank-issues.jq and prints its answer.
# $2: the number of the only issue that may be picked, or ""; $3: true when that one may have size L. The directory $1
# is for this script to work in. Needs gh.
rank_open_issues() {
  local dir="$1" given="${2:-}" large_too="${3:-true}" repo blocked issue labels
  repo="$(config_get repo)"
  # The list already says which issues have such links, which saves many questions.
  blocked="$(jq -r '.[] | select((.issue_dependencies_summary // {}).total_blocked_by != 0) | .number' "$dir/issues.json" | tr -d '\r')" || return 1
  : > "$dir/blockers"
  for issue in $blocked; do
    gh api --paginate "repos/$repo/issues/$issue/dependencies/blocked_by?per_page=100" \
      --jq ".[] | select(.state == \"open\") | {issue: \"$issue\", id, url: .html_url}" >> "$dir/blockers" || return 1
  done
  open_parents "$dir/issues.json" > "$dir/parents" || return 1
  # An issue the owner gave is worked on, postponed or not.
  : > "$dir/postponed-ready"
  if [ -z "$given" ]; then
    postponed_issues "$dir/issues.json" "$(config_get labels.ready)" > "$dir/postponed-ready" || return 1
  fi
  list_prs open > "$dir/prs.json" || return 1
  prs_of_issues "$dir/prs.json" > "$dir/prs-of-issues.json" || return 1
  labels="$(yq -o=json -I0 '.labels' "$(routines_config)")" || return 1
  jq -n --slurpfile issues "$dir/issues.json" --slurpfile blockers "$dir/blockers" --slurpfile parents "$dir/parents" \
    --slurpfile prs "$dir/prs-of-issues.json" --rawfile postponed "$dir/postponed-ready" '
      {issues: $issues[0], parents: ($parents | unique),
       blockers: (reduce $blockers[] as $b ({}; .[$b.issue] += [$b | {id, url}])),
       postponed: ($postponed | split("\n") | map(select(. != "") | split(" ") | {(.[0]): (.[2] == "true")}) | add // {}),
       pull_requests: ($prs[0] | map_values(.[0].number))}' |
    jq --argjson labels "$labels" --arg given "$given" --argjson large_too "$large_too" -f "$KIT/scripts/rank-issues.jq"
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
  jq -rs --arg claimed "$label" --argjson issue "$issue" '
    def is_claim: .name // "" | ascii_downcase == ($claimed | ascii_downcase);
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
          ($pr.closingIssuesReferences[] | ("/\($repo)/issues/\(.number)" as $address | select(.url | ascii_downcase | endswith($address))) | .number | tostring),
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

# Prints ci.required_checks, one name per line. A single name instead of a list counts too: ignoring it
# would let a pull request pass without its CI.
required_checks() {
  yq -r '[.ci.required_checks] | flatten | .[] | select(. != null and . != "")' "$(routines_config)" | tr -d '\r'
}

# Prints every check of commit $2 in repository $1 as "STATE NAME"; STATE is running, green or failed. A
# required check without a result counts as running: CI outside GitHub Actions reports only once it starts. Each
# call says itself that a failure must not pass as "nothing wrong", also where `set -e` does not apply. Needs gh.
ci_states() {
  local repo="$1" sha="$2" runs suites statuses required reported name missing=""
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
  required="$(required_checks)" || return 1
  reported="$(printf '%s\n' "$runs" "$statuses" | cut -d ' ' -f 2-)"
  while IFS= read -r name; do
    if [ -n "$name" ] && ! grep -qxF -- "$name" <<<"$reported"; then missing+="running $name (no result yet)"$'\n'; fi
  done <<<"$required"
  printf '%s\n' "$runs" "$suites" "$statuses" "$missing" | sed '/^$/d'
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

# Says that a config (merged file $1) still sets labels.shortlist. It has no effect any more, but it stops no run:
# projects get a new version of the kit without changing their config.
warn_old_shortlist() {
  if [ -n "$(yq -r '.labels.shortlist // ""' "$1")" ]; then
    echo "::warning::labels.shortlist has no effect any more: give an issue GitHub's own status Todo instead, and remove the setting from .routines/config.yml."
  fi
}

# Stops when a config (merged file $1) or an override file uses a name from an earlier kit version.
# Such a setting would be ignored silently, so say what replaces it.
refuse_old_names() {
  local cfg="$1" found="" old new
  while read -r old new; do
    if [ -f "${PROJECT_OVERRIDES:-.routines/overrides}/$old.md" ] ||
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
labels.todo GitHub's own issue status Todo, or labels.ready if that label means that triage is finished
labels.human labels.needs_decision for questions to you, labels.ready_for_human for work a human does
limits.todo_wip limits.todo_size, how many issues a script keeps in the status Todo
NAMES
  [ -n "$found" ] || return 0
  echo "::error::Names changed in the kit. Update .routines/config.yml (models, labels, limits, routines_enabled) and .routines/overrides/:$found"
  return 1
}
