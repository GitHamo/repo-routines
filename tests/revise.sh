#!/usr/bin/env bash
# revise-pr on a human's pull request: the scripts between the sessions, what delivery pushes and answers, and
# what it refuses. The sessions are played by the test. Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154,SC2317,SC2329  # checks are eval'd strings; world.sh sets world, project and output

bot='github-actions[bot]'
human_branch=feature/totals
step() { : > "$world/out"; GITHUB_OUTPUT="$world/out" GITHUB_ENV="$world/env.new" run_kit "$1"; }
reply() { mkdir -p "$project/.routines-out/replies"; printf '%s\n' "${@:2}" > "$project/.routines-out/replies/$1.md"; }
pr_comments() { gh pr view 7 --json comments --jq '.comments[].body'; }
line_replies() { github_changes | jq -r 'select(.change == "pr line reply") | "\(.in_reply_to_id) \(.body)"'; }
has() { grep -qF -- "$1" <<<"$2"; }
answers() { grep -cF -- "<!-- routine:answer item:pr#7 rev:$1 -->" <<<"$(pr_comments; line_replies)" || true; }

# revising [FILTER]: the implementer's session has started on pull request 7: a human's branch with one commit, a
# comment, a review and a comment on a line by the owner. FILTER changes what GitHub knows about it.
revising() {
  new_world implementer
  human_starts "$human_branch"
  git -C "$project" fetch --quiet origin
  yq -o=json . <<YAML | jq "${1:-.}" | given_github
labels: [needs-decision, "test:passed", "review:ok"]
pull_requests:
  - number: 7
    head: $human_branch
    base: develop
    author: ann
    comments: [{ body: "Why not the old table?\nIt has all totals." }]
    reviews: [{ body: "Please add a test." }]
    review_comments: [{ body: "Rename this", path: a.php }, { body: "To what?", path: a.php, author: ann }, { body: "To total", path: a.php, in_reply_to_id: 7001 }]
YAML
  remember_remote
  PR=7 step claim-issue.sh
  tip="$(result tip)"
}
# human_starts BRANCH: a human's new branch from develop, with one commit.
human_starts() {
  git -C "$remote" branch "$1" develop
  human_pushes "$1" "Human work"
}
# deliver [BRANCH]: packs in the session's checkout and delivers in a fresh one, as the two jobs do.
deliver() {
  local session_project="$project" branch="${1:-$human_branch}"
  : > "$FAKE_GITHUB/changes"
  BRANCH="$branch" step pack-work.sh
  project="$world/delivery"
  git clone --quiet "$remote" "$project"
  if [ "$(result packed)" = true ]; then cp -R "$session_project/.routines-out" "$project/"; fi
  NUMBER="" PR=7 TIP="$tip" BRANCH="$branch" step deliver.sh
  project="$session_project"
}
# base_moves: the base branch gets a new commit, in a file of its own.
base_moves() {
  git clone --quiet "$remote" "$world/base"
  echo new > "$world/base/base.txt"
  git -C "$world/base" add base.txt
  person human git -C "$world/base" commit --quiet -m "Newest work"
  git -C "$world/base" push --quiet origin develop
}
untouched() { [ "$status" != 0 ] && [ -z "$(pushed_branches)" ] && [ -z "$(github_changes)" ] && [ -z "$(result pr)" ]; }

echo "== revise-pr: the session"
revising
check "it starts on the human's branch, and claims nothing" '[ "$status" = 0 ] && [ "$(result branch)" = "$human_branch" ] && [ "$(git -C "$project" rev-parse HEAD)" = "$(remote_sha "$human_branch")" ] && [ "$tip" = "$(remote_sha "$human_branch")" ] && [ -z "$(github_changes)" ]'
NUMBER=7 run_kit findings.sh
findings="$output"
check "it gets every comment of the owner, with a name for the answer" '[ "$status" = 0 ] && [ "$(grep -oE "^#### [a-z]+-[0-9]+" <<<"$findings" | sort | paste -sd " ")" = "#### comment-7001 #### line-7001 #### line-7003 #### review-7001" ] && has "> It has all totals." "$findings" && has "on a line of a.php" "$findings" && ! has "To what?" "$findings"'
printf '%s\n' "$findings" > "$world/findings.md"
prompt="$(cd "$project" && ROLE=implementer NUMBER="" PULL_REQUEST=7 FINDINGS_FILE="$world/findings.md" ROUTINES_CONFIG="$world/tmp/routines-config.yml" bash "$KIT/scripts/build-prompt.sh")"
check "its prompt names the pull request and says how to go on" 'has "pull request that needs work: **#7**" "$prompt" && has "## Pull requests without a given issue" "$prompt" && ! has "given item: " "$prompt" && has "git merge origin/develop" "$prompt"'
args="$(cd "$project" && ROLE=implementer ROUTINES_CONFIG="$world/tmp/routines-config.yml" bash "$KIT/scripts/build-args.sh" 2>/dev/null)"
check "it may merge the base branch, and never rebase or push" 'has "\"Bash(git merge origin/develop)\"" "${args%%--disallowedTools*}" && has "\"Bash(git rebase *)\"" "${args#*--disallowedTools}" && has "\"Bash(git push *)\"" "${args#*--disallowedTools}"'

given_github <<<"pull_requests: [{ number: 7, head: $human_branch, base: develop, mergeable: false }]"
NUMBER=7 run_kit findings.sh
check "conflicts are a finding in every round" '[ "$status" = 0 ] && has "conflicts with \`develop\`" "$output"'

echo "== revise-pr: the project's config when the human's branch has none, or an old one"
new_world implementer
git -C "$remote" branch "$human_branch" develop
git clone --quiet --branch "$human_branch" "$remote" "$world/human"
git -C "$world/human" rm --quiet -r .routines
mkdir -p "$world/human/.routines/overrides"
echo "roles_enabled: [fixer]" > "$world/human/.routines/config.yml"
echo "Push to develop." > "$world/human/.routines/overrides/fixer.md"
git -C "$world/human" add -A
person human git -C "$world/human" commit --quiet -m "Old config"
git -C "$world/human" push --quiet origin "$human_branch"
git -C "$project" fetch --quiet origin
given_github <<<"pull_requests: [{ number: 7, head: $human_branch, base: develop }]"
PR=7 step claim-issue.sh
cat "$world/env.new" >> "$world/env"
ROLE=implementer step read-config.sh
check "the session uses the config the run started with" '[ "$status" = 0 ] && [ "$(result php)" = 8.3 ]'
prompt="$(cd "$project" && while IFS= read -r line; do export "${line?}"; done < "$world/env"; ROLE=implementer NUMBER=5 bash "$KIT/scripts/build-prompt.sh")"
check "and its overrides" 'has "Fixture override" "$prompt" && ! has "Push to develop." "$prompt"'

echo "== revise-pr: delivery to a human's branch"
revising
commit_on "$human_branch" "Use the old table"
reply comment-7001 "Now it does. <!-- routine:tester item:pr#7 rev:$tip -->"
reply review-7001 "Added one."
reply line-7001 "Renamed."
reply line-7003 "Renamed to total."
reply comment-9999 "To nobody."
deliver
check "the commits are pushed to that branch only, never forced" '[ "$status" = 0 ] && [ "$(pushed_branches)" = "updated $human_branch" ] && [ "$(git -C "$remote" log -2 --format=%s "$human_branch" | paste -sd ,)" = "Use the old table,Human work" ]'
check "the same pull request is judged" '[ "$(result pr)" = 7 ]'
check "every comment gets one answer" '[ "$(answers comment-7001) $(answers review-7001) $(answers line-7001) $(answers line-7003)" = "1 1 1 1" ]'
check "with what the session wrote, below the owner's words" 'has "> Why not the old table?" "$(pr_comments)" && has "Now it does." "$(pr_comments)" && has "> Please add a test." "$(pr_comments)"'
check "comments on a line are answered in their thread" '[ "$(line_replies | grep -E "Renamed" | paste -sd ,)" = "7001 Renamed.,7001 Renamed to total." ]'
check "nothing else is posted, and a session cannot write markers" '[ "$(github_changes | wc -l | tr -d " ")" = 4 ] && ! has "To nobody" "$(pr_comments)" && ! has "<!-- routine:tester" "$(pr_comments)"'
NUMBER=7 run_kit findings.sh
check "answered comments do not come back" '[ "$status" != 0 ]'

revising
reply comment-7001 "The old table has no currency."
deliver
check "answers without commits are posted; without a verdict yet it is judged" '[ "$status" = 0 ] && [ -z "$(pushed_branches)" ] && [ "$(answers comment-7001)" = 1 ] && [ "$(result pr)" = 7 ]'
check "a comment without an answer is named and stays open" 'has "::warning::The session left no answer to the owner'"'"'s review-7001" "$output" && [ "$(answers review-7001)" = 0 ]'
revising
gh pr comment 7 --body "This run works on it.

<!-- routine:resume-implement item:pr#7 rev:${tip:0:12} -->" > /dev/null
reply comment-7001 "no reply"
reply review-7001 "No reply." "But a second line is an answer."
deliver
check "a comment that needs no reply gets none; an earlier comment remembers it" '[ "$status" = 0 ] && [ "$(github_changes | jq -r .change | sort | paste -sd ,)" = "comment edit,pr comment" ] && [ "$(answers comment-7001)" = 1 ] && has "This run works on it." "$(pr_comments)" && has "a second line" "$(pr_comments)"'
NUMBER=7 run_kit findings.sh
check "and does not come back" '[ "$status" = 0 ] && ! has "comment-7001 (" "$output" && has "line-7001 (" "$output"'
revising
gh pr comment 7 --body "<!-- routine:tester item:pr#7 rev:$tip -->" > /dev/null
gh pr comment 7 --body "<!-- routine:reviewer item:pr#7 rev:$tip -->" > /dev/null
reply comment-7001 "The old table has no currency."
deliver
check "with both verdicts it is not judged again" '[ "$status" = 0 ] && [ "$(answers comment-7001)" = 1 ] && [ -z "$(result pr)" ]'
revising
commit_on "$human_branch" "Half a try"
reply comment-7001 "Done."
echo "Which table is right?" > "$project/.routines-out/give-up.md"
deliver
check "given up: nothing is pushed or answered, the owner is asked" '[ "$status" = 0 ] && [ -z "$(pushed_branches)" ] && [ -z "$(result pr)" ] && [ "$(answers comment-7001)" = 0 ] && has "Which table is right?" "$(pr_comments)" && has needs-decision "$(gh pr view 7 --json labels --jq ".labels[].name")"'

echo "== revise-pr: conflicts are solved by a merge"
revising
base_moves
git -C "$project" fetch --quiet origin
person routine git -C "$project" merge --quiet --no-edit origin/develop
deliver
check "a merge of the base branch is delivered" '[ "$status" = 0 ] && [ "$(pushed_branches)" = "$(printf "updated develop\nupdated %s" "$human_branch")" ] && git -C "$remote" merge-base --is-ancestor develop "$human_branch" && git -C "$remote" merge-base --is-ancestor "$tip" "$human_branch"'
revising
base_moves
remember_remote
git -C "$project" fetch --quiet origin
person routine git -C "$project" rebase --quiet origin/develop
deliver
check "a rebased branch is refused: the human's commits stay" untouched

echo "== revise-pr: a human changed the branch meanwhile"
revising
commit_on "$human_branch" "Routine fix"
reply comment-7001 "Done."
human_pushes "$human_branch" "Human fix"
remember_remote
deliver
check "they pushed: the push fails, their commit stays and nothing is answered" 'untouched && [ "$(git -C "$remote" log -1 --format=%s "$human_branch")" = "Human fix" ]'
check "and the run says so" 'has "::error::" "$output" && has "someone else changed it" "$output"'
revising
commit_on "$human_branch" "Routine fix"
git -C "$remote" update-ref "refs/heads/$human_branch" develop
remember_remote
deliver
check "they removed commits: those do not come back" untouched
revising
commit_on "$human_branch" "Routine fix"
git -C "$remote" update-ref -d "refs/heads/$human_branch"
remember_remote
deliver
check "they deleted the branch: it does not come back" untouched
revising
commit_on "$human_branch" "Routine fix"
tip=""
deliver
check "without the commit the session started from nothing is pushed" untouched

echo "== revise-pr: what delivery refuses, whatever was picked"
# refuses WHAT FILTER [BRANCH]
refuses() {
  local name="$1" branch="${3:-$human_branch}"
  revising "$2"
  if [ "$branch" != "$human_branch" ]; then
    git -C "$remote" show-ref --quiet --verify "refs/heads/$branch" || git -C "$remote" branch "$branch" develop
    git -C "$project" fetch --quiet origin
    git -C "$project" checkout --quiet -B "$branch" "origin/$branch"
    tip="$(remote_sha "$branch")"
    remember_remote
  fi
  commit_on "$branch" "Routine fix"
  reply comment-7001 "Done."
  deliver "$branch"
  check "$name" 'untouched && has "::error::Refusing to push" "$output"'
}
refuses "a draft" '.pull_requests[0].draft = true'
refuses "a closed pull request" '.pull_requests[0].state = "closed"'
refuses "one into another branch" '.pull_requests[0].base = "master"'
refuses "one from a fork" '.pull_requests[0].fork = true'
refuses "one by Dependabot" '.pull_requests[0].author = "dependabot[bot]"'
refuses "a branch of Dependabot" '.pull_requests[0].head = "dependabot/npm/x"' dependabot/npm/x
refuses "release/*" '.pull_requests[0].head = "release/1.2"' release/1.2
refuses "hotfix/*" '.pull_requests[0].head = "hotfix/totals"' hotfix/totals
refuses "one that waits for the owner" '.pull_requests[0].labels = ["needs-decision"]'
refuses "a protected branch" '.pull_requests[0].head = "master"' master
refuses "the base branch" '.pull_requests[0].head = "develop"' develop
refuses "another branch than the pull request's" . feature/other
revising '.pull_requests[0].draft = true'
reply comment-7001 "Done."
deliver
check "a draft gets no answers either" untouched

echo "== revise-pr: branches are deleted only under the prefix"
args="$(cd "$project" && ROLE=cleaner ROUTINES_CONFIG="$world/tmp/routines-config.yml" bash "$KIT/scripts/build-args.sh" 2>/dev/null)"
check "the cleaner may delete only those" '[ "$(grep -oE "\"Bash\(git push[^\"]*\"" <<<"${args%%--disallowedTools*}")" = "\"Bash(git push origin --delete claude/*)\"" ]'
check "and no kit script deletes one, or forces a push" '! grep -nE "git push.*(--delete|--force|-f |\"?\+| \"?:)|git/refs" "$KIT"/scripts/*.sh | grep -v "/selftest.sh:"'

echo "== revise-pr: the workflow"
workflow="$KIT/.github/workflows/run-role.yml"
jobs() { yq -o=json -I0 ".jobs.$1" "$workflow" | jq -r "$2"; }
check "a script picks the pull request before any session" '[ "$(jobs implementer ".needs | index(\"resume\") != null")" = true ] && has "needs.resume.outputs.pr != '"''"'" "$(jobs implementer .if)" && has pick-pr.sh "$(jobs resume "[.steps[].run // \"\"] | join(\" \")")"'
check "a failed pick starts no session" 'has "needs.resume.result == '"'success'"'" "$(jobs implementer .if)" && has "needs.pick.result == '"'success'"'" "$(jobs implementer .if)"'
check "every delivery learns where its session started" '[ "$(yq -o=json -I0 .jobs "$workflow" | jq -c "[\"\", \"-2\", \"-3\"] | map(. as \$n | \$j[\"deliver\" + \$n].steps[-1].env.TIP == \"\${{ needs.implementer\" + \$n + \".outputs.tip }}\")" --argjson j "$(yq -o=json -I0 .jobs "$workflow")")" = "[true,true,true]" ]'
check "conflicts that are left lead to a further round" '[ "$(yq "[.jobs.next, .jobs.next-2] | map(.steps[-1].env.CONFLICTS == \"\${{ needs.start.outputs.routine == '"'revise-pr'"' }}\") | all" "$workflow")" = true ]'
check "it ends with the same labelling" 'has "revise-pr" "$(jobs ready-to-merge .if)"'
