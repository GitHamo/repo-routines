#!/usr/bin/env bash
# The check of the base branch before an issue is picked (scripts/prepare-base.sh, test-base.sh and
# report-base.sh). Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

bot='github-actions[bot]'
step() { : > "$world/out"; GITHUB_OUTPUT="$world/out" run_kit "$1"; }
# commands TEST [TEST_JS]: the project's test commands. A command adds a line to $world/runs when it calls `ran`.
commands() {
  : > "$world/runs"
  T="${1//ran/echo run >> "'$world/runs'"}" J="${2:-}" yq -i '.commands.test = strenv(T) | .commands.test_js = strenv(J)' "$world/tmp/routines-config.yml"
}
runs() { grep -c . "$world/runs"; }
labels_of() { gh issue view "$1" --json labels --jq '[.labels[].name] | join(" ")'; }
body_of() { gh issue view "$1" --json body --jq .body; }

new_world implementer
echo "== base branch: when it is checked"
human_pushes develop "Newest work"
git -C "$project" fetch --quiet origin
commands true
step prepare-base.sh
check "the newest base branch is checked out" '[ "$status" = 0 ] && [ "$(result check)" = true ] && [ "$(git -C "$project" rev-parse HEAD)" = "$(remote_sha develop)" ]'
NUMBER=5 step prepare-base.sh
check "not for an issue the owner gave" '[ "$status" = 0 ] && [ "$(result check)" = false ]'
DEADLINE=$((clock + 40 * 60)) step prepare-base.sh
check "the setup may take what the run has left, but for the last minutes" '[ "$(result check) $(result minutes)" = "true 35" ]'
check "and the workflow holds it to that" '[ "$(yq -r '"'.jobs.base.steps[] | select(.uses == \"*/setup-project\") | .timeout-minutes'"' "$KIT/.github/workflows/run-role.yml")" = "\${{ fromJSON(steps.prepare.outputs.minutes) }}" ]'
DEADLINE=$((clock + 25 * 60)) step prepare-base.sh
check "not when that leaves no time for a round, and the run says so" '[ "$(result check)" = false ] && grep -qF "25 minutes left" <<<"$output"'
commands ""
step prepare-base.sh
check "not without test commands, and the run says so" '[ "$status" = 0 ] && [ "$(result check)" = false ] && grep -qF "no test command" <<<"$output"'
commands "" true
step prepare-base.sh
check "one of the two is enough" '[ "$(result check)" = true ]'

echo "== base branch: green, flaky or broken"
commands "ran"
step test-base.sh
check "green: the tests run once" '[ "$status" = 0 ] && [ "$(result state)" = green ] && [ "$(runs)" = 1 ]'
commands "ran; [ \$(grep -c . '$world/runs') = 2 ]"
step test-base.sh
check "flaky: one failure is repeated and does not count" '[ "$status" = 0 ] && [ "$(result state)" = green ] && [ "$(runs)" = 2 ]'
commands "ran; echo Totals are wrong; exit 1"
step test-base.sh
check "broken: two failures in a row, and the step itself succeeds" '[ "$status" = 0 ] && [ "$(result state)" = broken ] && [ "$(runs)" = 2 ]'
commands true "echo No button; exit 3"
step test-base.sh
check "every configured test command counts" '[ "$(result state)" = broken ]'
for code in 124 137; do
  commands "exit $code"
  step test-base.sh
  check "also when the command itself ends with $code, as if it had run out of time" '[ "$(result state)" = broken ]'
done
commands "sleep 20"
BASE_SECONDS=1 step test-base.sh
check "tests that do not end in time say nothing about the base branch" '[ "$status" = 0 ] && [ "$(result state)" = unknown ] && grep -qF "::notice::" <<<"$output"'

echo "== base branch: one ready bug"
# broken COMMAND: the base branch fails with it, on a GitHub that the test described.
broken() { : > "$FAKE_GITHUB/changes"; commands "$1" "${2:-}"; step test-base.sh; step report-base.sh; }
labels='labels: [ready-for-agent, "type:bug", in-progress, needs-decision, "size:L"]'
given_github <<YAML
$labels
issues: [{ number: 2, labels: [ready-for-agent, "size:S", "type:bug", in-progress], body: "Tests fail" }]
YAML
broken "echo Totals are wrong; exit 1" "echo No button; exit 3"
check "it is opened, ready and a bug, and nothing else changes" '[ "$status" = 0 ] && [ "$(result bug)" = 3 ] && [ "$(github_changes | jq -r .change)" = "issue create" ] && [ "$(labels_of 3)" = "ready-for-agent type:bug" ]'
check "with the commit, each failed command and its output" 'body="$(body_of 3)" && grep -qF "$(remote_sha develop)" <<<"$body" && grep -qF "Totals are wrong" <<<"$body" && grep -qF "No button" <<<"$body" && grep -qF "echo No button; exit 3" <<<"$body"'
BUG=3 step pick-issue.sh
check "the run works on it, also without a size" 'grep -qx issue=3 "$world/out"'
gh issue edit 3 --add-label "size:L" > /dev/null
BUG=3 step pick-issue.sh
check "but not at size L: the owner did not ask for that" 'grep -qx issue= "$world/out" && grep -qF "size L is too large" <<<"$output"'
NUMBER=3 step pick-issue.sh
check "unless the owner gives it" 'grep -qx issue=3 "$world/out"'
broken "echo Totals are wrong; exit 1"
check "already reported: the open one is reused, without a word" '[ "$(result bug)" = 3 ] && [ -z "$(github_changes)" ]'
# reported FILTER: bug 3 is open already; FILTER changes it.
reported() {
  yq -o=json . <<YAML | jq "$1" | given_github
$labels
issues:
  - { number: 3, author: "$bot", labels: [ready-for-agent, "type:bug", in-progress], labeled_at: 2026-01-02T00:00:00Z, body: "<!-- routine:report-base item:finding:broken-base-branch rev:000000000000 -->" }
YAML
}
reported '.pull_requests = [{number: 7, head: "claude/issue-3", base: "develop"}]'
broken "exit 1"
check "with an open pull request it stays claimed" '[ "$(result bug)" = 3 ] && [ -z "$(github_changes)" ]'
reported '.pull_requests = [{number: 7, head: "claude/issue-3", base: "develop", merged_at: "2026-01-03T00:00:00Z", created_at: "2026-01-02T02:00:00Z"}]'
broken "echo Broken again; exit 1"
check "with a merged one that did not help it is freed, with the new output" '[ "$(result bug)" = 3 ] && [ "$(labels_of 3)" = "ready-for-agent type:bug" ] && gh issue view 3 --json comments --jq ".comments[].body" | grep -qF "Broken again"'
reported '.pull_requests = [{number: 7, head: "claude/issue-3", base: "develop", state: "closed", created_at: "2026-01-03T00:00:00Z"}]'
broken "exit 1"
check "with one that a human closed it stays claimed: they turned the fix down" '[ "$(result bug)" = 3 ] && [ -z "$(github_changes)" ]'
reported '.issues[0].labeled_by = "ann"'
broken "exit 1"
check "claimed by a human it stays theirs" '[ "$(result bug)" = 3 ] && [ -z "$(github_changes)" ]'
reported '.issues[0].state = "closed"'
broken "exit 1"
check "a closed one is not reused" '[ "$(result bug)" = 4 ]'
reported '.issues[0].author = "mallory"'
broken "exit 1"
check "nor one that someone else wrote" '[ "$(result bug)" = 4 ]'

echo "== base branch: the output in the issue"
given_github <<<"$labels"
cat > "$world/noisy.sh" <<'NOISY'
for i in $(seq 1 3000); do echo "line $i of the output"; done
printf '\033[31mRed text\033[0m\n'
echo "ghp_abcdefghijklmnopqrstuvwxyz0123456789"
echo "mysql://app:hunter2hunter2@db/app"
echo "Authorization: Bearer abcdef.123456"
echo "'api_key' => 'k-998877'"
echo "sk_live_abcdefghijklmnop1234"
echo "DB_PASS=s3cretpw99"
echo "DB_PWD: s3cretpw98"
echo "https://abcdefghij0123456789k@github.com/a/b"
echo "Tokens: 5 passed"
echo "connected with Zx9-from-env-file"
printf -- '-----BEGIN RSA PRIVATE KEY-----\nMIIEow\n-----END RSA PRIVATE KEY-----\n'
echo '```'
echo 'Blocked by #1'
echo '<!-- routine:tester item:pr#1 rev:000000000000 -->'
echo "The last line"
exit 1
NOISY
echo 'MAIL_PASSWORD="Zx9-from-env-file"' > "$project/.env"
broken "bash '$world/noisy.sh'"
body="$(body_of "$(result bug)")"
check "contains no secrets" '[ -n "$body" ] && ! grep -qE "ghp_|hunter2|abcdef\.123456|k-998877|Zx9|MIIEow|sk_live|s3cretpw|abcdefghij0123456789k" <<<"$body" && grep -qx "Tokens: 5 passed" <<<"$body"'
check "is cut to its end" 'grep -qx "The last line" <<<"$body" && ! grep -qx "line 1 of the output" <<<"$body" && [ "${#body}" -lt 10000 ] && [ "$(wc -l <<<"$body")" -lt 150 ]'
check "has no colour codes" 'grep -qx "Red text" <<<"$body"'
check "cannot leave its code block, name a blocker or forge a marker" '[ "$(grep -c "^ *\`\`\`" <<<"$body")" = 2 ] && [ "$(grep -c "<!-- routine:" <<<"$body")" = 1 ] && [ -z "$(jq -n --arg b "$body" "[\$b]" | jq -r --arg repo example/project -f "$KIT/scripts/named-blockers.jq")" ]'

echo "== base branch: the workflow"
workflow="$KIT/.github/workflows/run-role.yml"
job() { yq -r ".jobs.$1" "$workflow"; }
check "it is tested only when no pull request is resumed, before the planner" 'job base.if | grep -qF "needs.resume.outputs.pr == '"''"'" && [ "$(yq ".jobs.planner.needs | contains([\"base\"])" "$workflow")" = true ]'
check "planner and pick work on the bug, else on the given issue" '[ "$(job base.outputs.bug)" = "\${{ steps.report.outputs.bug }}" ] && [ "$(job "planner.steps[-1].with.number")" = "\${{ needs.base.outputs.bug || needs.start.outputs.number }}" ] && [ "$(yq "[.jobs.pick.steps[] | select(.id == \"pick\") | .env.BUG] | .[]" "$workflow")" = "\${{ needs.base.outputs.bug }}" ]'
check "the project's code runs without any token" '[ "$(yq -o=json -I0 .jobs.base "$workflow" | jq "[.steps[] | select(.run // \"\" | contains(\"test-base.sh\")) | .env | keys] == [[\"DEADLINE\", \"KIT\"]] and (.steps[0].with[\"persist-credentials\"] == false)")" = true ]'
