#!/usr/bin/env bash
# Public repositories: no session starts when someone from outside wrote there (scripts/check-outsiders.sh).
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets status and output

outsiders() { run_kit check-outsiders.sh; }
refuses() { outsiders; [ "$status" = 1 ] && grep -qF "::error::" <<<"$output" && grep -qF -- "$1" <<<"$output"; }

echo "== outsiders: who wrote in a public repository"
new_world triager
given_github <<'YAML'
issues:
  - { number: 1, comments: [{ author: ann, association: COLLABORATOR }, { author: "helper[bot]" }] }
  - { number: 2, author: "github-actions[bot]" }
pull_requests:
  - { number: 3, head: develop, base: master, author: "dependabot[bot]", reviews: [{ author: owner }], review_comments: [{ author: owner }] }
YAML
outsiders
check "the owner, a collaborator and apps: the run goes on" '[ "$status" = 0 ] && [ -z "$(github_changes)" ]'
given_github <<<'issues: [{ number: 1, author: eve }]'
check "an issue from outside" 'refuses "/issues/1 by eve"'
given_github <<<'issues: [{ number: 1, author: eve, state: closed }]'
check "also a closed one: a session can search for it" 'refuses "/issues/1 by eve"'
given_github <<<'issues: [{ number: 1, comments: [{ author: eve }] }]'
check "a comment from outside on an issue of the owner" 'refuses " by eve"'
given_github <<<'issues: [{ number: 1, comments: [{ author: eve, association: CONTRIBUTOR }] }]'
check "someone whose change was merged once is still outside" 'refuses " by eve"'
given_github <<<'pull_requests: [{ number: 3, head: theirs, base: develop, author: eve, fork: true }]'
check "a pull request from outside" 'refuses "/pull/3 by eve"'
given_github <<<'pull_requests: [{ number: 3, head: develop, base: master, reviews: [{ author: eve }] }]'
check "a review from outside" 'refuses " by eve"'
given_github <<<'pull_requests: [{ number: 3, head: develop, base: master, review_comments: [{ author: eve }] }]'
check "a comment on a line from outside" 'refuses " by eve"'

start_job="$KIT/.github/workflows/run-role.yml"
check "every run of a public repository is checked before a routine is chosen, except the label sync" '
  [ "$(yq -r ".jobs.start.steps | map(.id // \"\") | .[-2:] | join(\" \")" "$start_job")" = "outsiders start" ] &&
  [ "$(yq -r ".jobs.start.steps[-2].if" "$start_job")" = "github.event.repository.private != true && inputs.role != '"'labels'"'" ]'
