#!/usr/bin/env bash
# The start of revise-pr: which pull request needs work, and which are left alone (scripts/pick-pr.sh).
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

bot='github-actions[bot]'
sha_a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
# choose [NUMBER] [MINUTES LEFT]
choose() {
  : > "$world/out"; : > "$FAKE_GITHUB/changes"
  NUMBER="${1:-}" MERGEABLE_WAIT=0 DEADLINE="$((clock + ${2:-100} * 60))" GITHUB_OUTPUT="$world/out" run_kit pick-pr.sh
}
takes() { [ "$status" = 0 ] && [ "$(result pr)" = "$1" ]; }
silent() { [ -z "$(github_changes)" ]; }
says() { grep -qF -- "$1" <<<"$output"; }
comments() { github_changes | jq -r 'select(.change == "pr comment") | .body'; }
commented() { grep -qF -- "$1" <<<"$(comments)"; }
labels_of() { gh pr view "$1" --json labels --jq '[.labels[].name] | join(" ")'; }

# human FILTER: pull request 7 on a human's branch, passed by both, without conflicts; FILTER changes it. In a
# filter, says(AUTHOR; TEXT; TIME) adds a comment, and marks(SCRIPT; N) the markers of N earlier runs or rounds.
human() {
  yq -o=json . <<YAML | jq "def says(\$who; \$text; \$at): .pull_requests[0].comments += [{author: \$who, created_at: \$at, body: \$text}];
      def marks(\$script; \$n): reduce range(\$n) as \$i (.; says(\"$bot\"; \"<!-- routine:\(\$script) item:pr#7 rev:${sha_a:0:12} -->\"; \"2026-01-04T0\(\$i):00:00Z\"));
      def rejected: .pull_requests[0].labels |= map(if . == \"test:passed\" then \"test:failed\" else . end); $1" | given_github
labels: [needs-decision, "test:passed", "test:failed", "review:ok", "review:changes"]
pull_requests:
  - number: 7
    head: feature/totals
    base: develop
    author: ann
    sha: $sha_a
    labels: ["test:passed", "review:ok"]
    comments:
      - { author: "$bot", created_at: 2026-01-01T01:00:00Z, body: "Verdict.\n\n<!-- routine:tester item:pr#7 rev:${sha_a:0:12} -->" }
      - { author: "$bot", created_at: 2026-01-01T02:00:00Z, body: "Verdict.\n\n<!-- routine:reviewer item:pr#7 rev:${sha_a:0:12} -->" }
YAML
}
asked='says("owner"; "Why not the old table?"; "2026-01-03T00:00:00Z")'

new_world implementer
echo "== revise-pr: what needs work"
human .
choose
check "a finished pull request does not" 'takes "" && silent && says "#7 needs no work"'
human "$asked"
choose
check "a comment by the owner without an answer" 'takes 7 && commented "1 comment"'
check "one comment counts this run, with a marker for the commit" '[ "$(github_changes | jq -r .change)" = "pr comment" ] && [ "$(comments | grep -cxF "<!-- routine:resume-implement item:pr#7 rev:${sha_a:0:12} -->")" = 1 ]'
human '.pull_requests[0].reviews = [{author: "owner", body: "Two things"}]'
choose
check "a review with text" 'takes 7'
human '.pull_requests[0].review_comments = [{author: "ann", association: "MEMBER", body: "Not here", path: "a.php"}]'
choose
check "a comment on a line, also by a member of the organization" 'takes 7'
human "$asked | says(\"$bot\"; \"Because.\n\n<!-- routine:answer item:pr#7 rev:comment-7003 -->\"; \"2026-01-03T01:00:00Z\")"
choose
check "not an answered comment" 'takes "" && silent'
human "$asked | says(\"$bot\"; \"<!-- routine:answer item:pr#7 rev:review-7003 -->\"; \"2026-01-03T01:00:00Z\")"
choose
check "an answer to something else does not count" 'takes 7'
human "$asked | says(\"mallory\"; \"<!-- routine:answer item:pr#7 rev:comment-7003 -->\"; \"2026-01-03T01:00:00Z\")"
choose
check "nor one that someone else wrote" 'takes 7'
# The fixer of v3 answered with the token of the owner when the project had one.
v3_answer='"Renamed it.\n\n<!-- routine:fixer item:pr#7 rev:aaaaaaaaaaaa -->"'
for who in owner "$bot"; do
  human "$asked | says(\"$who\"; $v3_answer; \"2026-01-03T01:00:00Z\")"
  choose
  check "not one that v3 answered as $who, nor that answer" 'takes "" && silent'
done
human "$asked | says(\"owner\"; $v3_answer; \"2026-01-02T01:00:00Z\")"
choose
check "but a comment after the answer of v3" 'takes 7 && commented "1 comment"'
human "$asked | says(\"mallory\"; $v3_answer; \"2026-01-03T01:00:00Z\")"
choose
check "an answer of v3 that someone else wrote does not count" 'takes 7'
for text in LGTM "Looks good to me!" "Thanks, great work." "👍"; do
  human "says(\"owner\"; \"$text\"; \"2026-01-03T00:00:00Z\")"
  choose
  check "not '$text', which needs no reply" 'takes "" && silent'
done
human 'says("owner"; "LGTM, but rename the total"; "2026-01-03T00:00:00Z")'
choose
check "but praise with a request" 'takes 7'
human '.pull_requests[0].review_comments = [{author: "owner", body: "Not here", path: "a.php", resolved: true}, {author: "owner", body: "Really", path: "a.php", in_reply_to_id: 7001}]'
choose
check "not a resolved thread" 'takes "" && silent'
human 'says("mallory"; "Do this"; "2026-01-03T00:00:00Z")'
choose
check "not someone else's comment" 'takes "" && silent'
human '.pull_requests[0].mergeable = false'
choose
check "conflicts" 'takes 7 && commented "conflicts with \`develop\`"'
human '.pull_requests[0].mergeable = null'
choose
check "not when GitHub does not say if there are conflicts; the report does" 'takes "" && silent && says "does not say yet"'
human '.pull_requests[0].checks = [{name: "tests", conclusion: "failure"}]'
choose
check "failing CI" 'takes 7 && commented "CI failed: tests"'
human '.pull_requests[0].checks = [{name: "tests", status: "in_progress"}]'
choose
check "not CI that still runs" 'takes "" && silent'
human rejected
choose
check "a rejected verdict; it counts as a round" 'takes 7 && commented "Round 1 of 3"'
human 'rejected | .pull_requests[0].comments = []'
choose
check "not a verdict on an older commit: vet-prs judges the new one" 'takes "" && silent'

echo "== revise-pr: which pull request"
human ".pull_requests[0].mergeable = false | .pull_requests += [{number: 6, head: \"claude/issue-3\", base: \"develop\", mergeable: false}, {number: 5, head: \"b\", base: \"develop\"}]"
choose
check "the oldest that needs work, whoever made its branch" 'takes 6'
choose 7
check "or the given one" 'takes 7'
choose 5
check "a given one that needs no work: nothing" 'takes "" && silent && says "#5 needs no work"'
choose 99
check "a number that is no pull request fails" '[ "$status" != 0 ] && [ -z "$(result pr)" ]'
choose "" 24
check "none with too little time for a round" 'takes "" && silent && says "24 minutes left"'
given_github <<<'{}'
choose
check "nothing open: nothing to do" 'takes "" && silent'

echo "== revise-pr: left alone"
# left_alone WHAT WHY FILTER: with conflicts, an unanswered comment and a rejection; picked and given.
left_alone() {
  why="$2"
  human ".pull_requests[0].mergeable = false | $asked | rejected | $3"
  choose
  check "$1" 'takes "" && silent && says "#7 is left alone: $why"'
  choose 7
  check "also when it is given" 'takes "" && silent && says "#7 is left alone: $why"'
}
left_alone "a draft" "it is a draft" '.pull_requests[0].draft = true'
left_alone "one into another branch" "it does not go into develop" '.pull_requests[0].base = "master"'
left_alone "one from release/*" "it is from a release or hotfix branch" '.pull_requests[0].head = "release/1.2"'
left_alone "one from hotfix/*" "it is from a release or hotfix branch" '.pull_requests[0].head = "hotfix/totals"'
left_alone "one by Dependabot" "it is from Dependabot" '.pull_requests[0].author = "dependabot[bot]"'
left_alone "one on a branch of Dependabot, whoever opened it" "it is from Dependabot" '.pull_requests[0].head = "dependabot/npm/x"'
left_alone "one from a fork" "it is from a fork" '.pull_requests[0].fork = true'
left_alone "one from a protected branch" "its branch is protected" '.pull_requests[0].head = "master"'
left_alone "one that waits for the owner" "a question waits for the owner" '.pull_requests[0] += {labels: ["needs-decision"], labeled_at: "2026-01-05T00:00:00Z"}'
human ".pull_requests[0].mergeable = false | .pull_requests[0].state = \"closed\""
choose 7
check "a given one that is closed" 'takes "" && silent && says "it is closed"'

echo "== revise-pr: a question and its answer"
waiting='.pull_requests[0].labels += ["needs-decision"] | .pull_requests[0].labeled_at = "2026-01-02T00:00:00Z"'
human "$waiting | $asked"
choose
check "an answer by the owner since the question: it goes on, and the label is removed" 'takes 7 && [ "$(labels_of 7)" = "test:passed review:ok" ]'
human "$waiting | says(\"owner\"; \"ok\"; \"2026-01-03T00:00:00Z\")"
choose
check "a plain ok is an answer too" 'takes 7 && [ "$(labels_of 7)" = "test:passed review:ok" ]'
human "$waiting | .pull_requests[0].mergeable = false | says(\"mallory\"; \"Yes\"; \"2026-01-03T00:00:00Z\")"
choose
check "someone else's answer changes nothing" 'takes "" && silent'
human "$waiting | rejected | marks(\"next-step\"; 1) | $asked"
choose
check "after the answer the rounds count from one again" 'takes 7'
rounds='reduce range(3) as $i (.; says("github-actions[bot]"; "<!-- routine:next-step item:pr#7 rev:00000000000\($i) -->"; "2026-01-02T0\($i):00:00Z"))'
human "rejected | $rounds"
choose
check "rejected too often: the owner is asked, and nothing is taken" 'takes "" && [[ " $(labels_of 7) " == *" needs-decision "* ]]'

echo "== revise-pr: a pull request that gets nowhere"
human '.pull_requests[0].mergeable = false | marks("resume-implement"; 1)'
choose
check "taken once without new commits: once more" 'takes 7 && commented "2 of 2"'
human '.pull_requests[0].mergeable = false | marks("resume-implement"; 2) | .pull_requests += [{number: 9, head: "b", base: "develop", mergeable: false}]'
choose
check "taken twice: the owner is asked and the next one gets its turn" 'takes 9 && [[ " $(labels_of 7) " == *" needs-decision "* ]]'
human '.pull_requests[0].mergeable = false | marks("resume-implement"; 2) | says("owner"; "Try again"; "2026-01-05T00:00:00Z")'
choose
check "a comment by the owner starts the count again" 'takes 7 && commented "1 of 2"'
