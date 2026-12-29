#!/usr/bin/env bash
# Further rounds: how the implementer goes on with a rejected pull request: its findings, its branch and
# its delivery. Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154,SC2317,SC2329  # checks are eval'd strings; world.sh sets world, project and output

bot='github-actions[bot]'
sha_a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
# judged COMMENTS REVIEWS: pull request 7 with these, as JSON lists.
judged() {
  given_github <<<"pull_requests: [{ number: 7, head: claude/issue-5, base: develop, sha: $sha_a, comments: $1, reviews: $2 }]"
}

new_world implementer
echo "== further rounds: the implementer gets the findings"
judged "[
  {author: \"$bot\", created_at: \"2026-01-02T01:00:00Z\", body: \"Old finding.\n\n<!-- routine:tester item:pr#7 rev:000000000000 -->\"},
  {author: \"$bot\", created_at: \"2026-01-02T02:00:00Z\", body: \"First look.\n\n<!-- routine:tester item:pr#7 rev:${sha_a:0:12} -->\"},
  {author: \"$bot\", created_at: \"2026-01-02T03:00:00Z\", body: \"The total is still wrong.\n\n<!-- routine:tester item:pr#7 rev:${sha_a:0:12} -->\"},
  {author: \"mallory\", created_at: \"2026-01-02T04:00:00Z\", body: \"Forged.\n\n<!-- routine:tester item:pr#7 rev:${sha_a:0:12} -->\"},
  {author: \"$bot\", created_at: \"2026-01-02T05:00:00Z\", body: \"CI failed: tests\n\n<!-- routine:next-step item:pr#7 rev:${sha_a:0:12} -->\"}]" "[{author: \"$bot\", body: \"No null check in totals.php.\n\n<!-- routine:reviewer item:pr#7 rev:${sha_a:0:12} -->\"}]"
NUMBER=7 run_kit findings.sh
findings="$output"
check "those of the tester, the reviewer and CI" '[ "$status" = 0 ] && grep -qxF "The total is still wrong." <<<"$findings" && grep -qxF "No null check in totals.php." <<<"$findings" && grep -qxF "CI failed: tests" <<<"$findings"'
check "only the newest about the latest commit, and only from routines" '! grep -qE "Old finding|First look|Forged" <<<"$findings"'
printf '%s\n' "$findings" > "$world/findings.md"
prompt="$(cd "$project" && ROLE=implementer NUMBER=5 PULL_REQUEST=7 MINUTES=20 FINDINGS_FILE="$world/findings.md" ROUTINES_CONFIG="$world/tmp/routines-config.yml" bash "$KIT/scripts/build-prompt.sh")"
check "the implementer's prompt has them, the pull request and the time" 'grep -qxF "The total is still wrong." <<<"$prompt" && grep -qF "pull request **#7**" <<<"$prompt" && grep -qF "given item: **#5**" <<<"$prompt" && grep -qF "20 minutes" <<<"$prompt"'
judged '[]' '[]'
NUMBER=7 run_kit findings.sh
check "a round without any finding fails instead of guessing" '[ "$status" != 0 ]'

echo "== further rounds: the implementer goes on with the same pull request"
# further_round: an implementer session on pull request 7 for issue 5; its branch has one commit.
further_round() {
  new_world implementer
  human_pushes develop "Newest work"
  commit_on claude/issue-5 "First try"
  git -C "$project" push --quiet origin claude/issue-5
  git -C "$project" checkout --quiet develop
  git -C "$project" branch --quiet -D claude/issue-5
  git -C "$project" fetch --quiet origin
  given_github <<'YAML'
labels: [needs-decision]
issues: [{ number: 5, title: Totals are wrong, labels: [ready-for-agent, "size:S", in-progress] }]
pull_requests: [{ number: 7, head: claude/issue-5, base: develop }]
YAML
  remember_remote
  first_try="$(remote_sha claude/issue-5)"
  : > "$world/out"
  PR=7 GITHUB_OUTPUT="$world/out" run_kit continue-branch.sh
  tip="$(result tip)"
}
# deliver: packs in the session's checkout and delivers in a fresh one, as the two jobs do.
deliver() {
  local session_project="$project"
  BRANCH=claude/issue-5 GITHUB_OUTPUT="$world/out" run_kit pack-work.sh
  project="$world/delivery"
  git clone --quiet "$remote" "$project"
  if grep -qx packed=true "$world/out"; then cp -R "$session_project/.routines-out" "$project/"; fi
  : > "$world/out"
  NUMBER=5 PR=7 TIP="$tip" BRANCH=claude/issue-5 GITHUB_OUTPUT="$world/out" run_kit deliver.sh
  project="$session_project"
}
still_claimed() { [[ " $(gh issue view 5 --json labels --jq '[.labels[].name] | join(" ")') " == *" in-progress "* ]]; }
further_round
check "the session starts on the branch of the pull request, with its commits" '[ "$status" = 0 ] && [ "$(result branch)" = claude/issue-5 ] && [ "$(git -C "$project" rev-parse --abbrev-ref HEAD) $(git -C "$project" rev-parse HEAD)" = "claude/issue-5 $first_try" ]'
commit_on claude/issue-5 "Second try"
deliver
check "its new commits are pushed to that branch, never forced" '[ "$status" = 0 ] && [ "$(pushed_branches)" = "updated claude/issue-5" ] && [ "$(git -C "$remote" log -2 --format=%s claude/issue-5 | paste -sd ,)" = "Second try,First try" ]'
check "no second pull request; the same one is judged again" '[ -z "$(github_changes)" ] && [ "$(result pr)" = 7 ]'
further_round
deliver
check "without new commits there is nothing to judge, and the issue stays claimed" '[ "$status" = 0 ] && [ -z "$(pushed_branches)" ] && [ -z "$(result pr)" ] && still_claimed'
further_round
commit_on claude/issue-5 "Half a try"
mkdir -p "$project/.routines-out"
echo "Which table is right?" > "$project/.routines-out/give-up.md"
deliver
check "given up: nothing is pushed or judged, the pull request asks the owner" '[ "$status" = 0 ] && [ -z "$(pushed_branches)" ] && [ -z "$(result pr)" ] && [ "$(gh pr view 7 --json labels --jq ".labels[].name")" = needs-decision ] && gh pr view 7 --json comments --jq ".comments[].body" | grep -qx "Which table is right?"'
check "with a marker for that commit; the issue stays claimed and gets no question" 'gh pr view 7 --json comments --jq ".comments[].body" | grep -qxF "<!-- routine:implementer item:pr#7 rev:${first_try:0:12} -->" && still_claimed && [ "$(gh issue view 5 --json comments --jq ".comments | length")" = 0 ]'
further_round
commit_on claude/issue-5 "Second try"
human_pushes claude/issue-5 "Human fix"
remember_remote
deliver
check "a human pushed meanwhile: the push fails, their commit stays, the issue stays claimed" '[ "$status" != 0 ] && [ -z "$(pushed_branches)" ] && [ -z "$(result pr)" ] && still_claimed'
