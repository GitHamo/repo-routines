#!/usr/bin/env bash
# Decides what follows a round on pull request NUMBER, after both verdicts and CI. Writes the step output step:
#   round  it was rejected, and there are rounds and time left: the implementer goes on
#   stop   it is finished, or nothing more can be done in this run
#   ask    it was rejected in as many rounds as contracts/routines.yml allows: labels.needs_decision
# Rejected: by the tester or the reviewer on the latest commit, or CI failed because of the change. A check
# that also fails on the base branch, was cancelled or could not start is not the change's fault.
# Each rejected round leaves one comment with a marker (contracts/markers.md). Counting those since the
# owner's last comment gives the rounds, whichever run they were in.
# LAST_ROUND=true: this run has no further round. Needs KIT, DEADLINE and a GH_TOKEN with contents, checks
# and statuses: read, pull-requests: write.
set -euo pipefail
: "${KIT:?KIT is required}" "${NUMBER:?NUMBER is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

repo="$(config_get repo)"
export GH_REPO="$repo"
rounds="$(yq -r '.routines.resolve-issue.rounds' "$KIT/contracts/routines.yml" | tr -d '\r')"
left="$(minutes_left)"

stop_because() { echo "::notice::#$NUMBER gets no further round: $1."; out step stop; exit 0; }

answer="$(gh api "repos/$repo/pulls/$NUMBER")"
read -r state draft sha base_sha < <(jq -r '"\(.state) \(.draft) \(.head.sha) \(.base.sha)"' <<<"$answer" | tr -d '\r')
[ "$state" = open ] || stop_because "it is closed"
[ "$draft" = false ] || stop_because "it is a draft"

# verdict ROLE PASSED FAILED: passed, rejected or none. The labels say what the verdict was, the marker
# that it is about the latest commit.
verdict() {
  local judged
  judged="$(judged_last "$1" "$NUMBER" "$sha")" || return 1
  if [ "$judged" != true ]; then echo none; return; fi
  jq -r --arg passed "$2" --arg failed "$3" '[.labels[].name | ascii_downcase] as $has
    | def labelled($name): $has | index([$name | ascii_downcase]) != null;
      if labelled($failed) then "rejected" elif labelled($passed) then "passed" else "none" end' <<<"$answer" | tr -d '\r'
}
tested="$(verdict tester "$(config_get labels.test_passed)" "$(config_get labels.test_failed)")"
reviewed="$(verdict reviewer "$(config_get labels.review_ok)" "$(config_get labels.review_changes)")"
failures="$(ci_failures "$repo" "$sha")"
if [ -n "$failures" ]; then
  known="$(ci_failures "$repo" "$base_sha")"
  failures="$(LC_ALL=C comm -23 <(printf '%s\n' "$failures") <(printf '%s\n' "$known"))"
fi

reasons=""
if [ "$tested" = rejected ]; then reasons+="- The tester rejected it."$'\n'; fi
if [ "$reviewed" = rejected ]; then reasons+="- The reviewer rejected it."$'\n'; fi
if [ -n "$failures" ]; then reasons+="- CI failed: ${failures//$'\n'/, }"$'\n'; fi
if [ -z "$reasons" ]; then
  [ "$tested" = passed ] || stop_because "the tester has no verdict on the latest commit"
  [ "$reviewed" = passed ] || stop_because "the reviewer has no verdict on the latest commit"
  problem="$(ci_problem "$repo" "$sha")"
  stop_because "${problem:-the tester, the reviewer and CI passed it}"
fi

# The commits of the rejected rounds since the owner's last comment, review text or comment on a line.
# In an organization, any member of it counts as the owner.
owner='(.author_association | IN("OWNER", "MEMBER")) and (.user.login != "github-actions[bot]") and (.body // "") != ""'
# shellcheck disable=SC2016  # $at belongs to jq
comments="$(gh api --paginate "repos/$repo/issues/$NUMBER/comments?per_page=100" --jq '.[] | .created_at as $at
  | if '"$owner"' then "\($at) owner"
    elif .user.login == "github-actions[bot]" then (.body // "") | split("\n")[]
      | scan("'"$(marker_line next-step "$NUMBER")"'") | "\($at) round \(.[0][:12])"
    else empty end')"
reviews="$(gh api --paginate "repos/$repo/pulls/$NUMBER/reviews?per_page=100" --jq ".[] | select($owner) | \"\(.submitted_at) owner\"")"
on_lines="$(gh api --paginate "repos/$repo/pulls/$NUMBER/comments?per_page=100" --jq ".[] | select($owner) | \"\(.created_at) owner\"")"
rejected="$(printf '%s\n' "$comments" "$reviews" "$on_lines" | LC_ALL=C sort |
  awk '$2 == "owner" { list = "" } $2 == "round" { list = list $3 "\n" } END { printf "%s", list }' | sort -u)"
revision="${sha:0:12}"
counted=true
if ! grep -qxF -- "$revision" <<<"$rejected"; then
  counted=false
  rejected+="${rejected:+$'\n'}$revision"
fi
count="$(wc -l <<<"$rejected" | tr -d ' ')"

if [ "$count" -ge "$rounds" ]; then
  step=ask
  next="No further round starts on its own. How should this pull request go on? A comment here by the owner starts the count again."
elif [ "${LAST_ROUND:-}" = true ]; then
  step=stop
  next="This run has no further round. A later run can go on."
elif [ "$left" -lt "$round_minutes" ]; then
  step=stop
  next="This run has too little time left for another round. A later run can go on."
else
  step=round
  next="The implementer now gets the findings for the next round."
fi

# The label first: when the comment then fails, the pull request still waits for the owner.
label="$(config_get labels.needs_decision)"
if [ "$step" = ask ] && [ -n "$label" ]; then gh pr edit "$NUMBER" --add-label "$label" > /dev/null; fi
if [ "$counted" = false ]; then
  gh pr comment "$NUMBER" --body-file - > /dev/null <<EOF
Round $count of $rounds was rejected:

$reasons
$next

<!-- routine:next-step item:pr#$NUMBER rev:$revision -->

---
_Automated by the $repo **next-step** script_
EOF
fi
out step "$step"
printf 'Round %s of %s of #%s was rejected, with %s minutes left: %s\n%s' "$count" "$rounds" "$NUMBER" "$left" "$step" "$reasons"
