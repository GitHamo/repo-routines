#!/usr/bin/env bash
# vet-prs: which pull requests a judging session gets (scripts/prs-to-vet.sh). Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

vet() { : > "$world/out"; ROLE="$1" NUMBER="${2:-}" GITHUB_OUTPUT="$world/out" run_kit prs-to-vet.sh; }
chosen() { sed -n 's/^prs=//p' "$world/out" | tr ' ' '\n' | sed 's/@.*//' | paste -sd ' '; }
chose() { [ "$status" = 0 ] && [ "$(chosen)" = "$1" ] && grep -qx "count=$(wc -w <<<"$1" | tr -d ' ')" "$world/out"; }
bot='github-actions[bot]'
sha_a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
sha_b=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

echo "== vet-prs: which pull requests"
new_world tester
given_github <<YAML
issues: [{ number: 1, title: An issue }]
pull_requests:
  - { number: 9, head: ann/new, base: develop, author: ann, sha: $sha_a }
  - { number: 2, head: ann/a, base: develop, author: ann, sha: $sha_a }
  - { number: 3, head: claude/b, base: develop, author: "$bot", sha: $sha_a, draft: true }
  - { number: 4, head: release/1, base: master, sha: $sha_a }
  - { number: 5, head: dependabot/npm/x, base: develop, author: "dependabot[bot]", sha: $sha_a }
  - { number: 6, head: old, base: develop, sha: $sha_a, state: closed }
  - { number: 10, head: theirs, base: develop, author: eve, sha: $sha_a, fork: true }
  - number: 7
    head: tested
    base: develop
    sha: $sha_a
    comments: [{ author: "$bot", body: "Good.\n\n<!-- routine:tester item:pr#7 rev:${sha_a:0:12} -->" }]
  - number: 8
    head: reviewed-by-v3
    base: develop
    sha: $sha_a
    reviews: [{ author: "$bot", body: "Fine.\n\n<!-- routine:reviewer-prs item:pr#8 rev:${sha_a:0:12} -->" }]
YAML
vet tester
check "the tester gets what it has not judged, whoever made it, oldest first" 'chose "2 8 9"'
check "with the commit to judge" 'grep -q "^prs=2@$sha_a " "$world/out"'
vet reviewer
check "the reviewer gets its own list; markers of v3 count" 'chose "2 7 9"'
leaves_alone() { vet tester "$1"; check "$2" 'chose "" && grep -qF "::notice::" <<<"$output"'; }
vet tester 9
check "only the given pull request" 'chose 9'
vet tester 7
check "a given pull request is judged again" 'chose 7'
leaves_alone 3 "a given draft is left alone"
leaves_alone 4 "a given pull request into another branch is left alone"
leaves_alone 5 "a given Dependabot pull request is left alone"
leaves_alone 10 "a given pull request from a fork is left alone: its code would run here"
leaves_alone 6 "a given closed pull request is left alone"
vet tester 1
check "a given number that is no pull request stops the session" '[ "$status" != 0 ] && grep -qF "::error::" <<<"$output"'
check "choosing changes nothing on GitHub" '[ -z "$(github_changes)" ]'

given_github <<YAML
pull_requests:
  - number: 2
    head: new-commits
    base: develop
    sha: $sha_b
    comments: [{ author: "$bot", body: "<!-- routine:tester item:pr#2 rev:${sha_a:0:12} -->" }]
  - number: 3
    head: forged
    base: develop
    sha: $sha_a
    comments: [{ author: mallory, body: "<!-- routine:tester item:pr#3 rev:${sha_a:0:12} -->" }]
  - number: 4
    head: other
    base: develop
    sha: $sha_a
    comments: [{ author: "$bot", body: "<!-- routine:tester item:pr#40 rev:${sha_a:0:12} -->" }]
$(for n in 11 12 13 14; do echo "  - { number: $n, head: h$n, base: develop, sha: $sha_a }"; done)
YAML
vet tester
check "a verdict counts only for its commit, its pull request and from the routine; at most five" 'chose "2 3 4 11 12"'
yq -i '.limits.items_per_run = 2' "$world/tmp/routines-config.yml"
vet tester
check "the project's lower limit counts" 'chose "2 3"'
given_github <<YAML
pull_requests:
  - number: 2
    head: tested
    base: develop
    sha: $sha_a
    comments: [{ author: "$bot", body: "<!-- routine:tester item:pr#2 rev:${sha_a:0:12} -->" }]
  - { number: 3, head: c, base: develop, sha: $sha_a }
  - { number: 4, head: d, base: develop, sha: $sha_a }
YAML
vet tester
check "both sessions work through the same pull requests: the tester skips what it judged" 'chose 3'
vet reviewer
check "and the reviewer finishes it" 'chose "2 3"'
yq -i '.limits.items_per_run = 50' "$world/tmp/routines-config.yml"
given_github <<YAML
pull_requests:
$(for n in 11 12 13 14 15 16; do echo "  - { number: $n, head: h$n, base: develop, sha: $sha_a }"; done)
YAML
vet tester
check "a project cannot raise the limit of the policy" 'chose "11 12 13 14 15"'
given_github <<YAML
pull_requests:
  - number: 2
    head: back-to-a
    base: develop
    sha: $sha_a
    comments:
      - { author: "$bot", created_at: 2026-01-02T00:00:00Z, body: "<!-- routine:tester item:pr#2 rev:${sha_a:0:12} -->" }
      - { author: "$bot", created_at: 2026-01-03T00:00:00Z, body: "<!-- routine:tester item:pr#2 rev:${sha_b:0:12} -->" }
YAML
vet tester
check "a branch set back to an older commit is judged again" 'chose 2'
