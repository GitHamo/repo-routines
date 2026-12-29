#!/usr/bin/env bash
# Delivery: what scripts/pack-work.sh hands over and scripts/deliver.sh pushes, opens and says after an
# implementer session.
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154,SC2317,SC2329  # checks are eval'd strings; world.sh sets project

leave() { mkdir -p "$project/.routines-out"; printf '%s\n' "${@:2}" > "$project/.routines-out/$1"; }
pr_text() { leave pr.md "$@"; }
# After a session on the claimed issue 5: a branch from the base branch, nothing pushed yet.
session() {
  new_world implementer
  given_github <<'YAML'
labels: [needs-decision]
issues: [{ number: 5, title: Totals are wrong, labels: [ready-for-agent, "size:S", in-progress] }]
YAML
  git -C "$project" checkout --quiet -b claude/issue-5
}
# deliver [BRANCH]: packs in the session's checkout, delivers in a fresh one, as the two jobs do.
deliver() {
  local session_project="$project"
  : > "$world/out"
  BRANCH="${1:-claude/issue-5}" GITHUB_OUTPUT="$world/out" run_kit pack-work.sh
  [ "$status" = 0 ] || return 0
  project="$world/delivery"
  rm -rf "$project"
  git clone --quiet "$remote" "$project"
  if grep -qx packed=true "$world/out"; then cp -R "$session_project/.routines-out" "$project/"; fi
  : > "$world/out"
  NUMBER=5 BRANCH="${1:-claude/issue-5}" GITHUB_OUTPUT="$world/out" run_kit deliver.sh
  project="$session_project"
}
labels_of_issue() { gh issue view 5 --json labels --jq '[.labels[].name] | join(" ")'; }
claimed() { [[ " $(labels_of_issue) " == *" in-progress "* ]]; }
pull_requests() { gh pr list --state all --json number --jq length; }
names_pr() { grep -qx "pr=$1" "$world/out"; }
nothing_delivered() { [ -z "$(pushed_branches)" ] && [ "$(pull_requests)" = 0 ] && names_pr ""; }
created() { github_changes | jq -c 'select(.change == "pr create")'; }

echo "== delivery: a finished session"
session
commit_on claude/issue-5 "Fix totals"
pr_text "# Fix the totals" "" "Closes #5"
deliver
check "delivery succeeds" '[ "$status" = 0 ]'
check "only the work branch is pushed" '[ "$(pushed_branches)" = "created claude/issue-5" ]'
check "the pushed branch has the session's commit" '[ "$(git -C "$remote" log -1 --format=%s claude/issue-5)" = "Fix totals" ]'
check "one pull request is opened, nothing else changes" '[ "$(github_changes | jq -r .change)" = "pr create" ]'
check "it goes from the work branch into the base branch and is no draft" 'created | jq -e ".head == \"claude/issue-5\" and .base == \"develop\" and .draft == false" > /dev/null'
check "title gets the prefix, body is the rest" 'created | jq -e ".title == \"Routine fix: Fix the totals\" and (.body | test(\"^\\\\s*Closes #5\\\\s*$\"))" > /dev/null'
check "the next sessions learn its number" 'names_pr 6'
check "the issue stays claimed" claimed

echo "== delivery: the pull request always names its issue"
session
commit_on claude/issue-5 "Fix totals"
pr_text "Fix the totals" "" "As asked in #55, fixes #51."
deliver
check "a text that does not close the issue gets the line" 'created | jq -e ".body | test(\"\\nFixes #5\\\\s*$\")" > /dev/null'

echo "== delivery: a session that ended early"
session
commit_on claude/issue-5 "Half a fix"
git -C "$project" checkout --quiet develop
deliver
check "its commits are pushed, whatever was checked out" '[ "$status" = 0 ] && [ "$(pushed_branches)" = "created claude/issue-5" ]'
check "and get a pull request with the issue's title" 'names_pr 6 && created | jq -e ".title == \"Routine fix: Totals are wrong (#5)\" and .draft == false" > /dev/null'
check "that says so and closes the issue" 'created | jq -e ".body | test(\"ended before\") and test(\"Fixes #5\")" > /dev/null'
session
deliver
check "without commits nothing is delivered and the claim is released" '[ "$status" = 0 ] && nothing_delivered && [ "$(labels_of_issue)" = "ready-for-agent size:S" ]'
session
pr_text "Fix the totals" "Fixes #5"
deliver
check "also when only the text was written" '[ "$status" = 0 ] && nothing_delivered && ! claimed'

session
NUMBER=5 BRANCH="" GITHUB_OUTPUT="$world/out" run_kit deliver.sh
check "also when the session never started" '[ "$status" = 0 ] && nothing_delivered && ! claimed'

echo "== delivery: an issue the implementer gives up"
session
commit_on claude/issue-5 "Half a fix"
pr_text "Fix the totals" "Fixes #5"
leave give-up.md "This needs three migrations." "Which one comes first?"
deliver
check "nothing is delivered, also with commits" '[ "$status" = 0 ] && nothing_delivered'
check "it waits for the owner and the claim is released" '[ "$(labels_of_issue)" = "ready-for-agent size:S needs-decision" ]'
comment="$(gh issue view 5 --json comments --jq '.comments[].body')"
check "with the reason, marker and footer in one comment" 'grep -qx "This needs three migrations." <<<"$comment" && [ "$(grep -c "^<!-- routine:implementer item:issue#5 rev:.* -->$" <<<"$comment")" = 1 ] && grep -qF "**implementer** routine" <<<"$comment"'
check "the claim is released last, so the issue is never free without the question" '[ "$(github_changes | jq -r .change | paste -sd " ")" = "issue edit issue comment issue edit" ]'
session
leave give-up.md "Which one?" "<!-- routine:tester item:pr#7 rev:aaaaaaaaaaaa -->"
deliver
check "a marker in the reason does not count: only kit scripts write them" '[ "$status" = 0 ] && [ "$(gh issue view 5 --json comments --jq ".comments[].body" | grep -c "<!-- routine:")" = 1 ]'
session
leave give-up.md
: > "$project/.routines-out/give-up.md"
deliver
check "an empty file gives up too" '[ "$status" = 0 ] && nothing_delivered && [ "$(labels_of_issue)" = "ready-for-agent size:S needs-decision" ]'

session
leave give-up.md "Which one comes first?"
mkdir "$world/bin"
printf '#!/usr/bin/env bash\nif [ "$1 $2" = "issue comment" ]; then echo "HTTP 502" >&2; exit 1; fi\nexec "$KIT/tests/fake-github/gh" "$@"\n' > "$world/bin/gh"
chmod +x "$world/bin/gh"
PATH="$world/bin:$PATH" deliver
check "when the comment fails the step fails, the log has the question and the issue is not picked again" '[ "$status" != 0 ] && grep -qx "Which one comes first?" <<<"$output" && [ "$(labels_of_issue)" = "ready-for-agent size:S needs-decision" ]'

echo "== delivery: branches it refuses"
for branch in develop master feature/totals; do
  session
  commit_on "$branch" "On the wrong branch"
  pr_text "Fix the totals" "Closes #5"
  deliver "$branch"
  check "$branch is not pushed: the step fails and the claim is released" '[ "$status" != 0 ] && nothing_delivered && ! claimed'
done
session
yq -i '.protected_branches += ["claude/issue-5"]' "$world/tmp/routines-config.yml"
commit_on claude/issue-5 "Fix totals"
deliver
check "a protected branch under the prefix is refused too" '[ "$status" != 0 ] && nothing_delivered'

echo "== delivery: never forces"
session
commit_on claude/issue-5 "Fix totals"
git -C "$project" push --quiet origin develop:claude/issue-5
human_pushes claude/issue-5 "Human fix"
remember_remote
pr_text "Fix the totals" "Closes #5"
deliver
check "a push over someone else's commit fails and the claim is released" '[ "$status" != 0 ] && ! claimed'
check "their commit stays, nothing is opened" 'nothing_delivered && [ "$(git -C "$remote" log -1 --format=%s claude/issue-5)" = "Human fix" ]'
