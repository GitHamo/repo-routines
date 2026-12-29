#!/usr/bin/env bash
# Rounds: what follows a judged round (scripts/next-step.sh). The clock is fixed.
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

bot='github-actions[bot]'
sha_a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
# judged FILTER: pull request 7, rejected by the tester and passed by the reviewer; FILTER changes it.
# `rejected(N)` in a filter adds the markers of N earlier rejected rounds, on January 2 at N o'clock.
judged() {
  : > "$FAKE_GITHUB/changes"
  yq -o=json . <<YAML | jq "def rejected(\$n): .pull_requests[0].comments += [range(\$n) | {author: \"$bot\",
      created_at: \"2026-01-02T0\(. + 1):00:00Z\", body: \"<!-- routine:next-step item:pr#7 rev:00000000000\(.) -->\"}]; $1" | given_github
labels: [needs-decision, "test:passed", "review:changes"]
pull_requests:
  - number: 7
    head: claude/issue-5
    base: master
    sha: $sha_a
    labels: ["test:failed", "review:ok"]
    comments: [{ author: "$bot", body: "<!-- routine:tester item:pr#7 rev:${sha_a:0:12} -->" }]
    reviews: [{ author: "$bot", body: "<!-- routine:reviewer item:pr#7 rev:${sha_a:0:12} -->" }]
  - { number: 90, head: master, base: develop, title: gives the base branch its checks }
YAML
}
passed='.pull_requests[0].labels = ["test:passed", "review:ok"]'
# next [MINUTES LEFT] [LAST_ROUND]
next() { : > "$world/out"; NUMBER=7 DEADLINE="$((clock + ${1:-100} * 60))" LAST_ROUND="${2:-}" GITHUB_OUTPUT="$world/out" run_kit next-step.sh; }
decides() { [ "$status" = 0 ] && [ "$(result step)" = "$1" ]; }
comments() { github_changes | jq -r 'select(.change == "pr comment") | .body'; }
silent() { [ -z "$(github_changes)" ]; }
asks() { decides ask && [ "$(github_changes | jq -c 'select(.change == "pr edit") | [.number, .add_labels, .remove_labels]')" = '[7,["needs-decision"],[]]' ]; }

echo "== rounds: rejected or not"
new_world implementer
judged .
next
check "rejected by the tester: next round" 'decides round'
check "one comment counts the round, with a marker for the commit and the reason" '[ "$(github_changes | jq -r .change)" = "pr comment" ] && [ "$(comments | grep -cx "<!-- routine:next-step item:pr#7 rev:${sha_a:0:12} -->")" = 1 ] && comments | grep -qF "Round 1 of 3" && comments | grep -qF "tester rejected"'
judged '.pull_requests[0].labels = ["test:passed", "review:changes"]'
next
check "rejected by the reviewer: next round" 'decides round && comments | grep -qF "reviewer rejected"'
judged "$passed | .pull_requests[0].checks = [{name: \"tests\"}]"
next
check "finished: stop, without a word" 'decides stop && silent'
judged "$passed | .pull_requests[0].checks = [{name: \"tests\", conclusion: \"failure\"}, {name: \"lint\"}]"
next
check "passed by both, but CI fails: next round, and the comment names the check" 'decides round && comments | grep -qF "CI failed: tests" && ! comments | grep -qF lint'
judged "$passed | .pull_requests[0].statuses = [{context: \"external\", state: \"failure\"}]"
next
check "a failed commit status is failing CI too" 'decides round && comments | grep -qF "CI failed: external"'
judged "$passed | .pull_requests[0].checks = [{name: \"tests\", conclusion: \"failure\"}] | .pull_requests[1].checks = [{name: \"tests\", conclusion: \"failure\"}]"
next
check "a check that also fails on the base branch is not the change's fault: stop" 'decides stop && silent && grep -qF "tests" <<<"$output"'
for conclusion in cancelled action_required startup_failure; do
  judged "$passed | .pull_requests[0].checks = [{name: \"tests\", conclusion: \"$conclusion\"}]"
  next
  check "a check that ended as $conclusion says nothing about the change: stop" 'decides stop && silent'
done
judged "$passed | .pull_requests[0].checks = [{name: \"tests\", status: \"in_progress\"}]"
next
check "CI still runs: stop" 'decides stop && silent'
judged '.pull_requests[0].comments = [] | .pull_requests[0].labels = ["review:ok", "test:failed"]'
next
check "no verdict on the latest commit: stop, an old label is no rejection" 'decides stop && silent'
judged '.pull_requests[0].draft = true'
next
check "a human made it a draft: stop" 'decides stop && silent'
judged '.pull_requests[0].state = "closed"'
next
check "closed or merged: stop" 'decides stop && silent'

echo "== rounds: passed by both, but with conflicts"
conflicts="$passed | .pull_requests[0].mergeable = false"
judged "$conflicts"
CONFLICTS=true next
check "in revise-pr: next round, which is not counted as rejected" 'decides round && silent'
judged "$conflicts"
CONFLICTS=true next 24
check "not with too little time" 'decides stop && silent'
judged "$conflicts"
CONFLICTS=true next 100 true
check "nor after the last round" 'decides stop && silent'
judged "$conflicts"
next
check "nor in resolve-issue" 'decides stop && silent'

echo "== rounds: at most three for each pull request"
judged 'rejected(1)'
next
check "one rejected round in an earlier run: this is the second" 'decides round && comments | grep -qF "Round 2 of 3"'
judged 'rejected(2)'
next
check "the third rejection: ask, with needs-decision" 'asks && comments | grep -qF "Round 3 of 3" && comments | grep -qF "?"'
check "the pull request stays open" '[ "$(gh pr view 7 --json state --jq .state)" = OPEN ]'
next 10
check "asked again about the same commit: it asks no second time" 'decides ask && [ "$(comments | grep -c "Round 3 of 3")" = 1 ]'
judged 'rejected(2)'
next 10
check "too little time does not hide the question" asks
judged 'rejected(2) | .pull_requests[0].comments += [{author: "mallory", body: "<!-- routine:next-step item:pr#7 rev:999999999999 -->"}] | .pull_requests[0].comments[1].author = "mallory"'
next
check "a marker someone else wrote does not count" 'decides round && comments | grep -qF "Round 2 of 3"'
judged "rejected(1) | .pull_requests[0].comments += [{author: \"$bot\", created_at: \"2026-01-02T08:00:00Z\", body: \"<!-- routine:next-step item:pr#7 rev:${sha_a:0:12} -->\"}]"
next
check "a round is counted once, also when the step runs again" 'decides round && silent'

echo "== rounds: a comment by the owner starts the count again"
judged 'rejected(3) | .pull_requests[0].comments += [{author: "owner", body: "Use the old table", created_at: "2026-01-02T09:00:00Z"}]'
next
check "a comment" 'decides round && comments | grep -qF "Round 1 of 3"'
judged 'rejected(3) | .pull_requests[0].comments += [{author: "owner", body: "Use the old table", created_at: "2026-01-02T01:30:00Z"}]'
next
check "rounds after the comment count" 'asks && comments | grep -qF "Round 3 of 3"'
judged 'rejected(3) | .pull_requests[0].reviews += [{author: "owner", body: "Use the old table", submitted_at: "2026-01-02T09:00:00Z"}]'
next
check "a review with text" 'decides round && comments | grep -qF "Round 1 of 3"'
judged 'rejected(3) | .pull_requests[0].review_comments = [{author: "owner", body: "Not here", created_at: "2026-01-02T09:00:00Z"}]'
next
check "a comment on a line" 'decides round && comments | grep -qF "Round 1 of 3"'
judged 'rejected(2) | .pull_requests[0].reviews += [{author: "owner", body: "", submitted_at: "2026-01-02T09:00:00Z"}]'
next
check "but not a review without text" asks
judged 'rejected(2) | .pull_requests[0].comments += [{author: "ann", association: "CONTRIBUTOR", body: "Me too", created_at: "2026-01-02T09:00:00Z"}]'
next
check "and not someone else's comment" asks

echo "== rounds: only with enough time"
judged .
next 25
check "25 minutes left: next round" 'decides round'
judged .
next 24
check "24 minutes left: stop; the round still counts and it does not ask" 'decides stop && [ "$(github_changes | jq -r .change)" = "pr comment" ] && comments | grep -qF "Round 1 of 3"'
judged .
next 100 true
check "the last round this run can do: stop, also with time left" 'decides stop && comments | grep -qF "Round 1 of 3"'
DEADLINE="" NUMBER=7 run_kit next-step.sh
check "without an end of the run it fails" '[ "$status" != 0 ]'
