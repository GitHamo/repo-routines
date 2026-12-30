#!/usr/bin/env bash
# Keeps limits.todo_size open issues in GitHub's own issue status Todo, the queue that scripts/pick-issue.sh
# takes from first:
#   - an issue that the owner postponed goes back to Backlog, once per postponement (postponed_issues in scripts/lib.sh)
#   - while there is room, issues that could be picked now move from Backlog to Todo: first those with the
#     parent issue or milestone of an issue in Todo, then the others, both in the order of scripts/rank-issues.jq
# Every open issue in Todo counts, also one that cannot be picked. Nothing else ever leaves Todo here: the owner fills
# the queue too. Does nothing in a run for one issue (NUMBER). A status that cannot be changed is a warning, no
# failure: the pick works without it. Needs KIT and a GH_TOKEN with issues: write and pull-requests: read.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

if [ -n "${NUMBER:-}" ]; then echo "This run is for #$NUMBER; the queue stays as it is."; exit 0; fi
size="$(config_get limits.todo_size)"
[[ "$size" =~ ^[0-9]+$ ]] || { echo "::error::limits.todo_size must be a whole number, 0 or more, not '$size'"; exit 1; }

repo="$(config_get repo)"
export GH_REPO="$repo"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

open_issues > "$work/issues.json"
if ! jq -e 'length == 0 or any(.[]; .status.name? != null)' "$work/issues.json" > /dev/null; then
  echo "::notice::GitHub gives no issue statuses for this repository, so there is no queue to fill."
  exit 0
fi

report=""
# set_status ISSUE STATUS: on GitHub and in the list. GitHub ignores a status it cannot give, so look at its answer.
set_status() {
  local now
  now="$(gh api --method PATCH "repos/$repo/issues/$1" --raw-field "status=$2" --jq '.status.name // ""' | tr -d '\r')" || now=""
  if [ "$now" != "$2" ]; then
    echo "::warning::#$1 could not be moved to $2"
    return 1
  fi
  jq --argjson n "$1" --arg name "$2" 'map(if .number == $n then .status = {name: $name} else . end)' "$work/issues.json" > "$work/changed.json"
  mv "$work/changed.json" "$work/issues.json"
}
has_todo() { jq -e --argjson n "$1" 'any(.[]; .number == $n and .status.name? == "Todo")' "$work/issues.json" > /dev/null; }

postponed_issues "$work/issues.json" > "$work/postponed"
while read -r issue comment handled; do
  if [ -z "$issue" ] || [ "$handled" = true ]; then continue; fi
  if has_todo "$issue"; then
    set_status "$issue" Backlog || continue
    report+="- #$issue: back to Backlog, the owner postponed it"$'\n'
  fi
  # From here on, Todo on this issue means that the owner wants it after all.
  text="$(gh api --paginate "repos/$repo/issues/$issue/comments?per_page=100" --jq ".[] | select(.id == $comment) | .body" | tr -d '\r')"
  gh api --method PATCH "repos/$repo/issues/comments/$comment" \
    --raw-field "body=$text"$'\n\n'"<!-- routine:fill-todo item:issue#$issue rev:comment-$comment -->" > /dev/null ||
    echo "::warning::The comment that postpones #$issue could not be marked; the next run handles it again"
done < "$work/postponed"

room=$((size - $(jq '[.[] | select(.status.name? == "Todo")] | length' "$work/issues.json" | tr -d '\r')))
if [ "$room" -gt 0 ]; then
  rank_open_issues "$work" > "$work/result.json"
  while [ "$room" -gt 0 ]; do
    next="$(jq -r --slurpfile open "$work/issues.json" '
      def themes: [(.parent_issue_url // empty), (.milestone.number? // empty | "milestone \(.)")];
      ([$open[0][] | select(.status.name? == "Todo") | themes[]] | unique) as $in_todo
      | [.candidates[].number as $n | $open[0][] | select(.number == $n and (.status.name? // "Backlog") == "Backlog")
          | {number, themed: any(themes[]; . as $theme | $in_todo | index([$theme]) != null)}]
      | (map(select(.themed)) + .)[0] | select(. != null)
      | "\(.number) \(if .themed then "same parent or milestone as an issue in Todo" else "next in order" end)"' "$work/result.json" | tr -d '\r')"
    [ -n "$next" ] || break
    # When one fails, the next ones would too.
    set_status "${next%% *}" Todo || break
    report+="- #${next%% *}: to Todo, ${next#* }"$'\n'
    room=$((room - 1))
  done
fi

in_todo="$(jq -r '[.[] | select(.status.name? == "Todo") | "#\(.number)"] | join(", ")' "$work/issues.json" | tr -d '\r')"
print_report "Queue" "${report}In Todo: ${in_todo:-none}."$'\n'
