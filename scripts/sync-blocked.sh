#!/usr/bin/env bash
# GitHub's blocking links decide what is blocked; the label labels.blocked only mirrors them.
# For every open issue, or only NUMBER:
#   - an open issue that the text names as a blocker (scripts/named-blockers.jq) becomes a link
#   - the label is set when a blocker is open, and removed when all known blockers are closed
#   - an issue with the label but without any known blocker gets labels.needs_decision and one
#     question, once. A parent issue with open sub-issues is not asked about.
# Issues with ready_for_human, duplicate or wontfix are left alone. What cannot be checked stays as it
# is; the script then handles the other issues and fails. Needs KIT and a GH_TOKEN with issues: write.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

number="${NUMBER:-}"
repo="$(config_get repo)"
blocked="$(config_get labels.blocked)"
needs_decision="$(config_get labels.needs_decision)"
export GH_REPO="$repo"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

gh api --paginate "repos/$repo/issues?state=open&per_page=100" > "$work/open.json"
# The id of every open issue that can be linked as a blocker: links take the id, not the number.
declare -A id_of=()
while read -r n id; do
  [ -z "$n" ] || id_of[$n]="$id"
done < <(jq -r '.[] | select(.pull_request | not) | "\(.number) \(.id)"' "$work/open.json" | tr -d '\r')

changes=""   # to the current issue, for the report
note() { changes+="${changes:+, }$1"; }

# ask ISSUE UPDATED_AT HAS_NEEDS_DECISION. The label comes first: when the comment then fails, the next
# run still asks.
ask() {
  [ "$3" = true ] || gh issue edit "$1" --add-label "$needs_decision" > /dev/null || return 1
  gh issue comment "$1" --body-file - > /dev/null <<EOF || return 1
This issue has the label \`$blocked\`, but no issue that blocks it is known. Which issue must be closed first?
Only an open issue of this repository counts, not a pull request.

Answer with "Blocked by" and its number, or remove \`$blocked\` if nothing blocks it. Then remove \`$needs_decision\`.

<!-- routine:sync-blocked item:issue#$1 rev:$2 -->

---
_Automated by the $repo **sync-blocked** script_
EOF
  note "asked what blocks it"
}

# Handles one issue and notes what changed. It runs where `set -e` does not apply, so each GitHub call
# says itself that a failure must stop this issue.
sync_issue() {
  local issue="$1" updated="$2" comment_count="$3" has_blocked="$4" has_needs_decision="$5"
  local links blocker named has_open_blocker=false has_known_blocker=false state sub_issues
  links="$(gh api --paginate "repos/$repo/issues/$issue/dependencies/blocked_by?per_page=100" --jq '.[] | "\(.state) \(.id)"')" || return 1
  if [ -n "$links" ]; then has_known_blocker=true; fi
  if grep -q "^open " <<<"$links"; then has_open_blocker=true; fi

  echo '[]' > "$work/comments.json"
  if [ "$comment_count" != 0 ]; then
    gh api --paginate "repos/$repo/issues/$issue/comments?per_page=100" | jq -s 'add // []' > "$work/comments.json" || return 1
  fi
  # On a public repository anyone can comment, so a stranger's comment does not block an issue.
  named="$(jq --argjson n "$issue" --slurpfile open "$work/open.json" '
      [$open[][] | select(.number == $n) | .body]
      + [.[] | select(.user.login == "github-actions[bot]" or (.author_association | IN("OWNER", "MEMBER", "COLLABORATOR"))) | .body]' \
      "$work/comments.json" | jq -r --arg repo "$repo" -f "$KIT/scripts/named-blockers.jq" | tr -d '\r')" || return 1
  for blocker in $named; do
    if [ "$blocker" = "$issue" ]; then continue; fi
    if [ -n "${id_of[$blocker]:-}" ]; then
      if ! grep -q " ${id_of[$blocker]}$" <<<"$links"; then
        gh api --method POST "repos/$repo/issues/$issue/dependencies/blocked_by" --field "issue_id=${id_of[$blocker]}" > /dev/null || return 1
        note "linked to its blocker #$blocker"
      fi
      has_open_blocker=true
    elif [ "$has_blocked" = true ] && [ "$has_known_blocker" = false ]; then
      # Closed, a pull request, or not there at all.
      if state="$(gh api "repos/$repo/issues/$blocker" --jq .state 2> "$work/error")"; then
        if [ "$state" = closed ]; then has_known_blocker=true; fi
      elif ! grep -q "HTTP 404" "$work/error"; then cat "$work/error" >&2; return 1; fi
    fi
  done

  [ -n "$blocked" ] || return 0
  if [ "$has_open_blocker" = true ]; then
    if [ "$has_blocked" = false ]; then
      gh issue edit "$issue" --add-label "$blocked" > /dev/null || return 1
      note "label added"
    fi
  elif [ "$has_blocked" = true ] && [ "$has_known_blocker" = true ]; then
    gh issue edit "$issue" --remove-label "$blocked" > /dev/null || return 1
    note "label removed: every blocker is closed"
  elif [ "$has_blocked" = true ] && [ -n "$needs_decision" ]; then
    if jq -e --arg n "$issue" 'any(.[]; .user.login == "github-actions[bot]"
        and ((.body // "") | test("<!-- routine:sync-blocked item:issue#" + $n + " ")))' "$work/comments.json" > /dev/null; then return 0; fi
    sub_issues="$(gh api --paginate "repos/$repo/issues/$issue/sub_issues?per_page=100" --jq '.[].state')" || return 1
    if grep -qx open <<<"$sub_issues"; then return 0; fi
    ask "$issue" "$updated" "$has_needs_decision" || return 1
  fi
}

# One line per issue to handle.
issues="$(jq -r --arg only "$number" --arg blocked "$blocked" --arg needs_decision "$needs_decision" \
  --arg human "$(config_get labels.ready_for_human)" --arg duplicate "$(config_get labels.duplicate)" \
  --arg wontfix "$(config_get labels.wontfix)" '
  .[] | select((.pull_request | not) and ($only == "" or (.number | tostring) == $only))
  | [.labels[].name | ascii_downcase] as $has
  | def labelled($name): $has | index([$name | ascii_downcase]) != null;
    select((labelled($human) or labelled($duplicate) or labelled($wontfix)) | not)
  | [.number, .updated_at, .comments, labelled($blocked), labelled($needs_decision)] | @tsv' "$work/open.json" | tr -d '\r' | sort -n)"

fail=0
report=""
while IFS=$'\t' read -r issue updated comment_count has_blocked has_needs_decision; do
  [ -n "$issue" ] || continue
  changes=""
  if ! sync_issue "$issue" "$updated" "$comment_count" "$has_blocked" "$has_needs_decision"; then
    note "could not be checked or changed completely"
    echo "::error::The blockers of #$issue could not be checked or changed completely"
    fail=1
  fi
  [ -z "$changes" ] || report+="- #$issue: $changes"$'\n'
done <<<"$issues"

[ -n "$report" ] || report="Nothing to change: the labels match GitHub's blocking links."$'\n'
print_report "Blocked issues" "$report"
exit "$fail"
