#!/usr/bin/env bash
# GitHub's blocking links decide what is blocked; scripts/sync-blocked.sh keeps the label in step.
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

# One line per change: "issue edit 3 +blocked -", "issue blocked by 3 2", "issue comment 3".
changes() {
  github_changes | jq -r '"\(.change) \(.number)" + (if .change == "issue edit" then " +\(.add_labels | join(",")) -\(.remove_labels | join(","))"
    elif .blocker then " \(.blocker)" else "" end)'
}
sync_blocked() { : > "$FAKE_GITHUB/changes"; run_kit sync-blocked.sh; }
changed() { [ "$status" = 0 ] && [ "$(changes)" = "$1" ]; }

echo "== blocked: the label mirrors GitHub's links"
new_world planner
given_github <<'YAML'
labels: [blocked]
issues:
  - { number: 1, state: closed }
  - { number: 2 }
  - { number: 3, blocked_by: [1, 2] }
  - { number: 4, blocked_by: [1], labels: [blocked] }
  - { number: 5, blocked_by: [2], labels: [blocked] }
  - { number: 6, blocked_by: [1] }
YAML
sync_blocked
check "added with an open blocker, removed when all are closed, otherwise left alone" 'changed "$(printf "issue edit 3 +blocked -\nissue edit 4 + -blocked")"'
sync_blocked
check "a second run changes nothing" 'changed ""'

echo "== blocked: blockers named only in text"
# Issue 9 with the given text; the issues 1 (closed), 2 and 3 exist.
issue_with_text() {
  TEXT="$1" yq '.issues[-1].body = strenv(TEXT)' <<'YAML' | given_github
labels: [blocked, needs-decision]
issues:
  - { number: 1, state: closed }
  - { number: 2 }
  - { number: 3 }
  - { number: 9 }
YAML
  sync_blocked
}
# links WHAT NUMBERS TEXT: the text of issue 9 makes these issues its blockers.
links() {
  issue_with_text "$3"
  want="$(for blocker in $2; do echo "issue blocked by 9 $blocker"; done)"
  [ -z "$2" ] || want+=$'\n'"issue edit 9 +blocked -"
  check "$1" 'changed "$want"'
}
links "a sentence" "2" "Totals are wrong. Blocked by #2, see there."
links "several in one sentence" "2 3" "It depends on #3 and #2."
links "bold, as an address" "2" "**Blocked by:** https://github.com/example/project/issues/2"
links "a section with a list" "2 3" $'## Blocked by\n\n- #2: needs the table\n- [ ] Totals (#3)\n\n## Notes\n\n- #1'
links "only up to the next heading" "2" $'## Blocked by\n- #2\n## Related\n- #3'
links "a section that says none" "" $'## Blocked by\n\n- None (can start immediately), split from #2'
links "an issue only mentioned" "" "See #2. This blocks #3."
links "a denial" "" "Not blocked by #2, no longer blocked by #3."
links "another repository" "" "Blocked by other/project#2"
links "code, a quote and a hidden comment" "" $'`blocked by #2`\n```\nblocked by #2\n```\n> blocked by #3\n<!-- Blocked by #2\n-->'
links "titles between them" "2 3" "Blocked by: #2 (the schema), #3 (the API)"
links "repeated words" "2 3" "This issue is blocked by #2 and by #3."
links "this repository by name" "2" "Depends on example/project#2"
links "other denials and a question" "" $'This isn\'t blocked by #2.\nThis is **not** blocked by #2.\nNot actually blocked by #2.\nIs this blocked by #2?'
links "what blocks another issue" "" $'#3 is blocked by #2\nPR #5 depends on #2'
links "a list that ends without a heading" "2" $'Blocked by:\n- #2\n\nRelated:\n- #3'
links "text below a section that says none" "" $'## Blocked by\n\nNone - can start immediately.\n\n#3 is a follow-up'
links "a list with an introduction" "2 3" $'## Blocked by\n\nThese tickets:\n\n- #2\n  needs the table\n- #3'
links "itself, a closed issue and one that does not exist" "" "Blocked by #9, #1, #77"
issue_with_text "Blocked by #2"
sync_blocked
check "a link is made once" 'changed ""'

given_github <<'YAML'
labels: [blocked]
issues:
  - { number: 2 }
  - { number: 5, comments: [{ author: "github-actions[bot]", body: "Blocked by #2" }] }
  - { number: 6, comments: [{ author: ann, association: MEMBER, body: "Blocked by #2" }] }
  - { number: 7, comments: [{ author: mallory, body: "Blocked by #2" }] }
YAML
sync_blocked
check "comments of a routine or a project member count, a stranger's do not" 'changed "$(printf "issue blocked by 5 2\nissue edit 5 +blocked -\nissue blocked by 6 2\nissue edit 6 +blocked -")"'

echo "== blocked: a label without a known blocker"
given_github <<'YAML'
labels: [blocked, needs-decision]
issues:
  - { number: 1, state: closed }
  - { number: 2 }
  - { number: 3, labels: [blocked] }
  - { number: 4, labels: [blocked], body: "Blocked by #1" }
  - { number: 5, labels: [blocked], sub_issues: [1, 2] }
  - { number: 6, labels: [blocked, needs-decision], sub_issues: [1] }
YAML
sync_blocked
check "one question; none when the text names a closed blocker or for a parent with open sub-issues" 'changed "$(printf "issue edit 3 +needs-decision -\nissue comment 3\nissue edit 4 + -blocked\nissue comment 6")"'
check "the question ends with a marker and the footer" 'gh issue view 3 --json comments --jq ".comments[0].body" | grep -qE "^<!-- routine:sync-blocked item:issue#3 rev:[0-9TZ:-]+ -->$" && gh issue view 3 --json comments --jq ".comments[0].body" | tail -1 | grep -q "^_Automated"'
gh issue edit 3 --remove-label needs-decision > /dev/null
sync_blocked
check "it is asked only once" 'changed ""'
gh issue comment 3 --body "x" > /dev/null
jq '(.issues[] | select(.number == 3) | .comments[-1]) += {author: "owner", association: "OWNER", body: "Blocked by #2"}' "$FAKE_GITHUB/state.json" > "$world/new" && mv "$world/new" "$FAKE_GITHUB/state.json"
sync_blocked
check "the owner's answer becomes a link" 'changed "issue blocked by 3 2"'

echo "== blocked: what is left alone"
given_github <<'YAML'
labels: [blocked, needs-decision, ready-for-human, duplicate, wontfix]
issues:
  - { number: 2 }
  - { number: 3, blocked_by: [2], labels: [ready-for-human] }
  - { number: 4, labels: [blocked, duplicate] }
  - { number: 5, labels: [blocked, wontfix] }
pull_requests:
  - { number: 6, head: develop, base: master, body: "Blocked by #2", labels: [blocked] }
YAML
sync_blocked
check "human work, duplicates, wontfix and pull requests" 'changed ""'

given_github <<'YAML'
labels: [blocked]
issues:
  - { number: 2 }
  - { number: 3, blocked_by: [2] }
  - { number: 4, blocked_by: [2] }
YAML
: > "$FAKE_GITHUB/changes"
NUMBER=4 run_kit sync-blocked.sh
check "a run for a given issue touches only that one" 'changed "issue edit 4 +blocked -"'

given_github <<'YAML'
labels: [blocked, needs-decision]
issues:
  - { number: 2 }
  - { number: 3, labels: [blocked], comments: [{ body: Hi }] }
  - { number: 4, blocked_by: [2] }
YAML
github_down_for() { mkdir -p "$world/bin"; cat > "$world/bin/gh" <<'GH'
#!/usr/bin/env bash
if [[ "$*" == *"$GITHUB_IS_DOWN_FOR"* ]]; then echo "HTTP 502" >&2; exit 1; fi
exec "$KIT/tests/fake-github/gh" "$@"
GH
chmod +x "$world/bin/gh"; }
github_down_for
for question in issues/3/comments issues/3/sub_issues; do
  : > "$FAKE_GITHUB/changes"
  PATH="$world/bin:$PATH" GITHUB_IS_DOWN_FOR="$question" run_kit sync-blocked.sh
  check "no answer about $question: no question, the others are handled, the job fails" '[ "$status" != 0 ] && [ "$(changes | grep -v "^issue edit 4 ")" = "" ]'
done
check "the others are handled" 'gh issue view 4 --json labels --jq ".labels[].name" | grep -qx blocked'

echo "== blocked: more comments than one page"
given_github <<'YAML'
labels: [blocked, needs-decision]
issues:
  - { number: 2 }
  - { number: 9, body: "Blocked by #2", comments: [{ body: First }, { body: Second }] }
  - number: 10
    labels: [blocked]
    comments: [{ author: "github-actions[bot]", body: "What blocks it?\n\n<!-- routine:sync-blocked item:issue#10 rev:x -->" }, { body: Later }]
YAML
# Older versions of gh print every page as a list of its own. Here a page has one comment.
mkdir "$world/pages"
printf '#!/usr/bin/env bash\nif [[ "$*" == *"/comments?"* ]]; then "$KIT/tests/fake-github/gh" "$@" | command jq -c ".[] | [.]"; exit; fi\nexec "$KIT/tests/fake-github/gh" "$@"\n' > "$world/pages/gh"
chmod +x "$world/pages/gh"
PATH="$world/pages:$PATH" sync_blocked
check "a blocker is linked once, and an earlier question is found on any page" 'changed "$(printf "issue blocked by 9 2\nissue edit 9 +blocked -")"'
