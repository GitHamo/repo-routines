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

# Did role $1 judge commit $3 of pull request $2 last? Prints true or false, from the newest marker in
# its comments and reviews (contracts/markers.md): the verdict labels say what that judgement was.
# Anyone can write a marker, so only those written with the job's own token count. Needs gh.
judged_last() {
  local role="$1" pr="$2" sha="$3" repo names old new filter comments reviews revision
  repo="$(config_get repo)"
  names="$role"
  while read -r old new; do
    if [ "$new" = "$role" ]; then names+="|$old"; fi
  done <<<"$renamed_roles"
  # One line per marker: when it was written, and its revision.
  # shellcheck disable=SC2016  # $at belongs to jq
  filter='.[] | select(.user.login == "github-actions[bot]") | (.submitted_at // .created_at) as $at
    | (.body // "") | split("\n")[]
    | scan("^\\s*<!-- *routine:(?:'"$names"') +item:pr#'"$pr"' +rev:([0-9a-f]{12,40}) *-->\\s*$") | "\($at) \(.[0])"'
  comments="$(gh api --paginate "repos/$repo/issues/$pr/comments?per_page=100" --jq "$filter")" || return 1
  reviews="$(gh api --paginate "repos/$repo/pulls/$pr/reviews?per_page=100" --jq "$filter")" || return 1
  revision="$(printf '%s\n' "$comments" "$reviews" | LC_ALL=C sort | tail -n 1 | cut -d ' ' -f 2)"
  if [ -n "$revision" ] && [[ "$sha" == "$revision"* ]]; then echo true; else echo false; fi
}

# Prints why CI of commit $2 in repository $1 is not green: "CI did not succeed: NAME", or "CI has not
# finished: NAME" when nothing failed yet. Prints nothing when it is green or there is no CI. Each call
# says itself that a failure must not pass as "nothing wrong", also where `set -e` does not apply. Needs gh.
ci_problem() {
  local repo="$1" sha="$2" runs suites statuses all line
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
  all="$runs"$'\n'"$suites"$'\n'"$statuses"
  if line="$(grep -m 1 "^failed " <<<"$all")"; then echo "CI did not succeed: ${line#* }"
  elif line="$(grep -m 1 "^running " <<<"$all")"; then echo "CI has not finished: ${line#* }"; fi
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
