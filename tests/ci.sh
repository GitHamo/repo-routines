#!/usr/bin/env bash
# Waiting for CI: when scripts/wait-for-ci.sh lets the run go on. Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

new_world reviewer
# Time passes only in `sleep`, a fake one: the next line of $world/later changes GitHub (a jq filter).
mkdir "$world/bin"
cat > "$world/bin/sleep" <<'SH'
#!/usr/bin/env bash
echo "$1" >> "$FAKE_GITHUB/../slept"
filter="$(sed -n 1p "$FAKE_GITHUB/../later")"
sed -i 1d "$FAKE_GITHUB/../later"
[ -n "$filter" ] || exit 0
jq "$filter" "$FAKE_GITHUB/state.json" > "$FAKE_GITHUB/state.new" && mv "$FAKE_GITHUB/state.new" "$FAKE_GITHUB/state.json"
SH
chmod +x "$world/bin/sleep"
# wait_for CHECKS [CHANGE...]: a pull request with these checks, and what changes at each sleep.
wait_for() {
  given_github <<<"pull_requests: [{ number: 7, head: a, base: develop, sha: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa, checks: $1 }]"
  : > "$world/slept"
  printf '%s\n' "${@:2}" > "$world/later"
  NUMBER=7 PATH="$world/bin:$PATH" run_kit wait-for-ci.sh
}
slept() { wc -l < "$world/slept" | tr -d ' '; }

echo "== ci: the run waits until CI has finished"
wait_for '[{ name: tests }]'
check "green: goes on at once" '[ "$status" = 0 ] && [ "$(slept)" = 0 ]'
wait_for '[]'
check "no CI at all: goes on at once" '[ "$status" = 0 ] && [ "$(slept)" = 0 ]'
wait_for '[{ name: tests, conclusion: failure }, { name: lint, status: in_progress }]' '.check_runs[1] += {status: "completed", conclusion: "failure"}'
check "after a failure it still waits for the other checks, so that one round gets all failures" '[ "$status" = 0 ] && [ "$(slept)" = 1 ]'
wait_for '[{ name: tests, conclusion: failure }]'
check "failed and nothing runs any more: goes on at once" '[ "$status" = 0 ] && [ "$(slept)" = 0 ]'
wait_for '[{ name: tests, status: in_progress }]' '' '.check_runs[0] += {status: "completed", conclusion: "success"}'
check "running: waits until it is done" '[ "$status" = 0 ] && [ "$(slept)" = 2 ]'
wait_for '[{ name: tests, status: queued }]' '.pull_requests[0].sha = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"'
check "looks at the latest commit each time" '[ "$status" = 0 ] && [ "$(slept)" = 1 ]'
CI_WAIT_SECONDS=0 wait_for '[{ name: tests, status: in_progress }]'
check "stops waiting after its limit and says so" '[ "$status" = 0 ] && [ "$(slept)" = 0 ] && grep -qF "::warning::" <<<"$output"'
DEADLINE="$((clock + 5 * 60))" wait_for '[{ name: tests, status: in_progress }]'
check "never waits longer than the run has left" '[ "$status" = 0 ] && [ "$(slept)" = 0 ] && grep -qF "::warning::" <<<"$output"'

echo "== ci: checks the project requires"
yq -i '.ci.required_checks = ["tests", "ci/circleci: check"]' "$world/tmp/routines-config.yml"
wait_for '[]' '.check_runs = [{ name: "tests", sha: .pull_requests[0].sha, status: "completed", conclusion: "success" }]' '.statuses = [{ context: "ci/circleci: check", sha: .pull_requests[0].sha, state: "pending" }]' '.statuses[0].state = "success"'
check "waits until every one has a result, also one that is reported late" '[ "$status" = 0 ] && [ "$(slept)" = 3 ]'
CI_WAIT_SECONDS=0 wait_for '[{ name: tests }]'
check "the warning names the one that is missing" 'grep -q "::warning::.*ci/circleci: check" <<<"$output"'
check "waiting changes nothing on GitHub" '[ -z "$(github_changes)" ]'
