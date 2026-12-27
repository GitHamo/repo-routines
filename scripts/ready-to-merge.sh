#!/usr/bin/env bash
# Decides for every open pull request whether it is finished, and sets or removes the label
# labels.ready_to_merge. Finished: into the base branch, not a draft, passed by the tester and the
# reviewer on the latest commit, CI green (or no CI at all) and no conflicts. Only this script
# touches the label. What cannot be checked is not finished; the script then also fails.
# Needs KIT and a GH_TOKEN with contents, issues, checks and statuses: read, pull-requests: write.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

repo="$(config_get repo)"
base="$(config_get base_branch)"
label="$(config_get labels.ready_to_merge)"
[ -n "$label" ] || { echo "::notice::labels.ready_to_merge is empty: this project does not use the label."; exit 0; }
export GH_REPO="$repo"

# The functions below print why a pull request is not finished, or nothing. They run where `set -e`
# does not apply, so each GitHub call says itself that a failure must not pass as "nothing wrong".

ci_problem() {
  local sha="$1" runs suites statuses all line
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

conflict_problem() {
  local pr="$1" sha="$2" answer mergeable head
  # GitHub works this out after the first question, so ask again.
  for _ in 1 2 3 4 5; do
    answer="$(gh api "repos/$repo/pulls/$pr" --jq '"\(.mergeable) \(.head.sha)"')" || return 1
    read -r mergeable head <<<"$answer"
    [ "$mergeable" = null ] || break
    sleep "${MERGEABLE_WAIT:-5}"
  done
  if [ "$head" != "$sha" ]; then echo "new commits arrived"
  elif [ "$mergeable" = false ]; then echo "it has conflicts"
  elif [ "$mergeable" != true ]; then echo "GitHub does not say yet if it has conflicts"; fi
}

problem() {
  local pr="$1" sha="$2" role judged found
  for role in tester reviewer; do
    judged="$(judged_last "$role" "$pr" "$sha")" || return 1
    [ "$judged" = true ] || { echo "the last verdict of the $role is not about the latest commit"; return; }
  done
  found="$(ci_problem "$sha")" || return 1
  [ -n "$found" ] || found="$(conflict_problem "$pr" "$sha")" || return 1
  echo "$found"
}

answer="$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100")"
# One line per pull request: number, latest commit, has the label, and what its own fields rule out.
prs="$(jq -r --arg base "$base" --arg ready "$label" \
  --arg test_passed "$(config_get labels.test_passed)" --arg test_failed "$(config_get labels.test_failed)" \
  --arg review_ok "$(config_get labels.review_ok)" --arg review_changes "$(config_get labels.review_changes)" '
  .[] | [.labels[].name | ascii_downcase] as $has
  | def labelled($name): $has | index([$name | ascii_downcase]) != null;
    [.number, .head.sha, labelled($ready),
      (if .draft then "it is a draft"
       elif .base.ref != $base then "it does not go into \($base)"
       elif labelled($test_failed) then "the tester rejected it"
       elif labelled($test_passed) | not then "the tester has not passed it"
       elif labelled($review_changes) then "the reviewer rejected it"
       elif labelled($review_ok) | not then "the reviewer has not passed it"
       else "" end)] | @tsv' <<<"$answer" | tr -d '\r' | sort -n)"

fail=0
report=""
# set_label PR FLAG DONE: a failure must not keep the label stale on the other pull requests.
set_label() {
  if gh pr edit "$1" "$2" "$label" > /dev/null; then line+=" (label $3)"; else
    line+=" (label NOT $3)"
    echo "::error::The label '$label' of #$1 could not be changed. Does it exist? Run the routine 'labels'."
    fail=1
  fi
}
while IFS=$'\t' read -r pr sha has_label reason; do
  [ -n "$pr" ] || continue
  if [ -z "$reason" ] && ! reason="$(problem "$pr" "$sha")"; then
    reason="it could not be checked"
    echo "::error::#$pr could not be checked"
    fail=1
  fi
  if [ -z "$reason" ]; then
    line="#$pr finished"
    if [ "$has_label" = false ]; then set_label "$pr" --add-label added; fi
  else
    line="#$pr not finished: $reason"
    if [ "$has_label" = true ]; then set_label "$pr" --remove-label removed; fi
  fi
  report+="- $line"$'\n'
done <<<"$prs"

[ -n "$report" ] || report="No open pull requests."$'\n'
printf '%s' "$report"
if [ "$(config_get report.step_summary)" = true ]; then
  { echo "**Ready to merge · $repo**"; echo; printf '%s' "$report"; } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
fi
exit "$fail"
