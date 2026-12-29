#!/usr/bin/env bash
# Claiming: what scripts/claim-issue.sh does before an implementer session. Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

claim() { : > "$world/out"; NUMBER="$1" GITHUB_OUTPUT="$world/out" run_kit claim-issue.sh; }
current_branch() { git -C "$project" rev-parse --abbrev-ref HEAD; }

echo "== claim: the picked issue"
new_world implementer
given_github <<'YAML'
labels: [in-progress]
issues: [{ number: 5, title: Totals are wrong, labels: [ready-for-agent, "size:S"] }]
YAML
human_pushes develop "Newest work"
git -C "$project" fetch --quiet origin
git -C "$project" checkout --quiet -b elsewhere
claim 5
check "it gets the label for claimed issues and keeps the others" '[ "$status" = 0 ] && [ "$(gh issue view 5 --json labels --jq "[.labels[].name] | join(\" \")")" = "ready-for-agent size:S in-progress" ]'
check "nothing else changes on GitHub" '[ "$(github_changes | jq -r .change)" = "issue edit" ] && [ -z "$(pushed_branches | grep -v develop)" ]'
check "the session starts on a branch for the issue" 'grep -qx "branch=claude/issue-5" "$world/out" && [ "$(current_branch)" = claude/issue-5 ]'
check "made from the newest base branch" '[ "$(git -C "$project" rev-parse HEAD)" = "$(remote_sha develop)" ]'

echo "== claim: a branch of an earlier run"
git -C "$project" push --quiet origin claude/issue-5 claude/issue-5:claude/issue-5-2
git -C "$project" checkout --quiet elsewhere
git -C "$project" branch --quiet -D claude/issue-5
git -C "$project" fetch --quiet origin
claim 5
check "is left alone: the session gets a new name" 'grep -qx "branch=claude/issue-5-3" "$world/out" && [ "$(current_branch)" = claude/issue-5-3 ]'

echo "== claim: when it cannot"
new_world implementer
given_github <<'YAML'
issues: [{ number: 5 }]
YAML
claim 5
check "without the label in the project the step fails and names no branch" '[ "$status" != 0 ] && ! grep -q "^branch=." "$world/out"'
