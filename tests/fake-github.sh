#!/usr/bin/env bash
# The fake GitHub itself: what a test describes is what the kit reads, every change can be read
# back, and a call the fake does not know fails the test. Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2030,SC2031,SC2034,SC2154  # checks are eval'd strings; world.sh sets project and output

echo "== fake GitHub: described state"
new_world fixer
given_github <<'YAML'
labels: [needs-human, wontfix]
issues:
  - { number: 1, title: Base work, state: closed }
  - { number: 2, title: Schema }
  - number: 3
    title: Totals are wrong
    labels: ["type:bug", todo]
    blocked_by: [1, 2]
    comments:
      - { author: ann, body: Still happens }
pull_requests:
  - number: 4
    head: develop
    base: master
    checks:
      - { name: tests, conclusion: failure }
      - { name: lint, status: in_progress }
YAML
export FAKE_GITHUB_REMOTE="$remote"
repo_api="repos/$GITHUB_REPOSITORY"
check "issues with their labels" '[ "$(gh issue list --label todo --json number,title --jq ".[] | \"\(.number) \(.title)\"")" = "3 Totals are wrong" ]'
check "closed issues only when asked for" '[ "$(gh issue list --json number --jq length) $(gh issue list --state all --json number --jq length)" = "2 3" ]'
check "blocking links with their state" '[ "$(gh api "$repo_api/issues/3/dependencies/blocked_by" --jq ".[] | \"\(.number) \(.state)\"")" = "$(printf "1 closed\n2 open")" ]'
check "comments, both ways to read them" '[ "$(gh issue view 3 --json comments --jq ".comments[0].author.login")" = ann ] && [ "$(gh api "$repo_api/issues/3/comments" --jq ".[].body")" = "Still happens" ]'
run_kit pr-checks.sh 4
check "check results of the pull request's latest commit" 'grep -q "^head $(remote_sha develop) " <<<"$output" && grep -q "^completed.failure.tests" <<<"$output" && grep -q "^in_progress.-.lint" <<<"$output"'
old_sha="$(remote_sha develop)"
human_pushes develop "Another commit"
check "a new commit has no check results yet, the old one keeps them" '[ "$(for sha in "$(remote_sha develop)" "$old_sha"; do gh api "$repo_api/commits/$sha/check-runs" --jq .total_count; done | paste -sd " ")" = "0 2" ]'
check "only a single pull request says if it is mergeable" '[ "$(gh api "$repo_api/pulls/4" --jq .mergeable) $(gh api "$repo_api/pulls" --jq ".[0] | has(\"mergeable\")")" = "true false" ]'

echo "== fake GitHub: changes"
run_kit sync-labels.sh
check "label sync succeeds" '[ "$status" = 0 ]'
check "a renamed label is one edit" '[ "$(github_changes | jq -c "select(.change == \"label edit\")")" = "{\"change\":\"label edit\",\"label\":\"needs-human\",\"name\":\"ready-for-human\"}" ]'
check "a missing label is created, an existing one is not" 'made="$(github_changes | jq -r "select(.change == \"label create\") | .name")"; grep -qx "size:S" <<<"$made" && ! grep -qxE "wontfix|todo" <<<"$made"'
gh issue edit 3 --add-label size:S --remove-label todo > /dev/null
gh issue comment 3 --body "On it" > /dev/null
check "changes are recorded in order" '[ "$(github_changes | tail -n 2 | jq -r "\"\(.change) \(.number)\"")" = "$(printf "issue edit 3\nissue comment 3")" ]'
check "and the next read sees them" '[ "$(gh issue view 3 --json labels,comments --jq "[.labels[].name, .comments[].body] | join(\" \")")" = "type:bug size:S Still happens On it" ]'

echo "== fake GitHub: unexpected calls"
# A kit whose script makes one unknown call and hides that it failed.
mkdir -p "$world/kit/scripts"
echo 'gh repo delete example/project >/dev/null 2>&1 || true' > "$world/kit/scripts/careless.sh"
report="$(fail=0; KIT="$world/kit"; run_kit careless.sh; echo "status=$status fail=$fail")"
check "the test fails even if the script hides the error" 'grep -qx "status=0 fail=1" <<<"$report"'
check "the message names the script and the call" 'grep -qF "FAIL  careless.sh made an unexpected GitHub call: gh repo delete example/project" <<<"$report"'
unknown() { ! "$@" >/dev/null 2>&1 && [ -s "$FAKE_GITHUB/unexpected" ] && : > "$FAKE_GITHUB/unexpected"; }
check "an unknown flag, field, path or method is unexpected too" 'unknown gh pr list --json number --search x && unknown gh pr list --head none --json nubmer && unknown gh api "$repo_api/actions/runs" && unknown gh api -X DELETE "$repo_api/issues/3"'
check "git cannot leave the machine" '! git ls-remote https://github.com/example/project >/dev/null 2>"$world/git-error" && grep -q "not allowed" "$world/git-error"'
