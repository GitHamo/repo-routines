#!/usr/bin/env bash
# The check at the end of a session (scripts/check-session.sh). Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets status and output

sha_a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
# session ROLE ACTION OWN_LOGIN [PRS] [RUN_CLAUDE]
session() { ROLE="$1" ACTION="$2" OWN_LOGIN="$3" PRS="${4:-}" RUN_CLAUDE="${5:-true}" run_kit check-session.sh; }
passes() { session "$@"; [ "$status" = 0 ]; }
fails_with() { local text="$1"; shift; session "$@"; [ "$status" = 1 ] && grep "^::error::" <<<"$output" | grep -qF -- "$text"; }
verdict_on() {
  given_github <<YAML
pull_requests:
  - { number: 7, head: a, base: develop, sha: $sha_a, comments: [{ author: "github-actions[bot]", body: "Good.\n\n<!-- routine:tester item:pr#7 rev:$1 -->" }] }
  - { number: 8, head: b, base: develop, sha: $sha_a }
YAML
}

echo "== session: Claude ran and did its work"
new_world tester
verdict_on "${sha_a:0:12}"
check "started with a token" 'passes triager success skipped'
check "started with the machine's own login" 'passes triager skipped success'
check "not started: the run fails" 'fails_with "Claude did not run" triager skipped skipped'
check "a role that needs no Claude" 'passes cleaner skipped skipped "" false'
check "a judge without a pull request" 'passes tester skipped skipped'
check "a judge with a pull request, but not started" 'fails_with "Claude did not run" tester skipped skipped "7@$sha_a"'
check "a verdict on the commit it got" 'passes tester skipped success "7@$sha_a"'
check "no verdict on one of them" 'fails_with "on: #8." tester skipped success "7@$sha_a 8@$sha_a"'
check "the verdict of another role does not count" 'fails_with "on: #7." reviewer skipped success "7@$sha_a"'
verdict_on aaaaaaaaaaab
check "a mistyped commit does not count" 'fails_with "on: #7." tester skipped success "7@$sha_a"'

action="$KIT/.github/actions/run-role/action.yml"
check "it is the last step of every session, without a condition" '
  [ "$(yq -r ".runs.steps[-1].run" "$action")" = "bash \"\$KIT/scripts/check-session.sh\"" ] && [ "$(yq -r ".runs.steps[-1] | has(\"if\")" "$action")" = false ]'
check "and it knows both steps that start Claude" '
  [ "$(yq -r "[.runs.steps[] | select(.name == \"Run Claude Code*\") | .id] | join(\" \")" "$action")" = "claude_action claude_own" ] &&
  [ "$(yq -r ".runs.steps[-1].env | .ACTION + .OWN_LOGIN" "$action")" = "\${{ steps.claude_action.outcome }}\${{ steps.claude_own.outcome }}" ]'
