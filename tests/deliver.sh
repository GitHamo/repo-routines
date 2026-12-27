#!/usr/bin/env bash
# Delivery: what scripts/deliver.sh pushes and opens after an implementer session.
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2154,SC2317,SC2329  # checks are eval'd strings; world.sh sets project

pr_text() { mkdir -p "$project/.routines-out"; printf '%s\n' "$@" > "$project/.routines-out/pr.md"; }
nothing_delivered() { [ -z "$(pushed_branches)" ] && [ -z "$(github_changes)" ]; }

echo "== delivery: new work branch"
new_world implementer
commit_on claude/5-totals "Fix totals"
pr_text "# Fix the totals" "" "Closes #5"
run_kit deliver.sh
check "delivery succeeds" '[ "$status" = 0 ]'
check "only the work branch is pushed" '[ "$(pushed_branches)" = "created claude/5-totals" ]'
check "the pushed branch has the session's commit" '[ "$(git -C "$remote" log -1 --format=%s claude/5-totals)" = "Fix totals" ]'
check "one pull request is opened, nothing else changes" '[ "$(github_changes | jq -r .change)" = "pr create" ]'
check "it goes from the work branch into the base branch" 'github_changes | jq -e ".head == \"claude/5-totals\" and .base == \"develop\" and .draft == false" > /dev/null'
check "title gets the prefix, body is the rest" 'github_changes | jq -e ".title == \"Routine fix: Fix the totals\" and (.body | test(\"^\\\\s*Closes #5\\\\s*$\"))" > /dev/null'

echo "== delivery: more commits for an open pull request"
new_world implementer
commit_on claude/5-totals "Fix totals"
git -C "$project" push --quiet origin claude/5-totals
given_github <<'YAML'
pull_requests:
  - { number: 6, head: claude/5-totals, base: develop }
YAML
remember_remote
commit_on claude/5-totals "Handle refunds"
pr_text "Fix the totals" "Closes #5"
run_kit deliver.sh
check "delivery succeeds" '[ "$status" = 0 ]'
check "the branch gets the new commit on top" '[ "$(pushed_branches)" = "updated claude/5-totals" ] && [ "$(git -C "$remote" log -2 --format=%s claude/5-totals)" = "$(printf "Handle refunds\nFix totals")" ]'
check "no second pull request" '[ -z "$(github_changes)" ]'
remember_remote
run_kit deliver.sh
check "without new commits nothing is delivered" '[ "$status" = 0 ] && nothing_delivered'

echo "== delivery: no done file"
new_world implementer
commit_on claude/5-totals "Half a fix"
run_kit deliver.sh
check "nothing is delivered without the file" '[ "$status" = 0 ] && nothing_delivered'
mkdir -p "$project/.routines-out"
: > "$project/.routines-out/pr.md"
run_kit deliver.sh
check "nothing is delivered with an empty file" '[ "$status" = 0 ] && nothing_delivered'

echo "== delivery: branches it refuses"
new_world implementer
pr_text "Fix the totals" "Closes #5"
commit_on develop "Straight to the base branch"
run_kit deliver.sh
check "the base branch is not pushed, without an error" '[ "$status" = 0 ] && nothing_delivered'
commit_on feature/totals "On a human's branch name"
run_kit deliver.sh
check "another branch name stops the run" '[ "$status" != 0 ] && nothing_delivered'
git -C "$project" checkout --quiet --detach
run_kit deliver.sh
check "a commit on no branch is not pushed, without an error" '[ "$status" = 0 ] && nothing_delivered'

echo "== delivery: never forces"
new_world implementer
commit_on claude/5-totals "Fix totals"
git -C "$project" push --quiet origin claude/5-totals
human_pushes claude/5-totals "Human fix"
remember_remote
commit_on claude/5-totals "Handle refunds"
pr_text "Fix the totals" "Closes #5"
run_kit deliver.sh
check "a push over someone else's commit fails" '[ "$status" != 0 ]'
check "their commit stays, nothing is opened" 'nothing_delivered && [ "$(git -C "$remote" log -1 --format=%s claude/5-totals)" = "Human fix" ]'
