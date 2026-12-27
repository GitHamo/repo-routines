#!/usr/bin/env bash
# vet-prs: which pull requests a judging session gets (scripts/prs-to-vet.sh), and when a pull request
# is finished (scripts/ready-to-merge.sh). Sourced by scripts/selftest.sh.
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
  - number: 7
    head: tested
    base: develop
    sha: $sha_a
    comments: [{ author: "$bot", body: "Good. <!-- routine:tester item:pr#7 rev:${sha_a:0:12} -->" }]
  - number: 8
    head: reviewed-by-v3
    base: develop
    sha: $sha_a
    reviews: [{ author: "$bot", body: "Fine. <!-- routine:reviewer-prs item:pr#8 rev:${sha_a:0:12} -->" }]
YAML
vet tester
check "the tester gets what it has not judged, whoever made it, oldest first" 'chose "2 8 9"'
check "with the commit to judge" 'grep -q "^prs=2@$sha_a " "$world/out"'
vet reviewer
check "the reviewer gets its own list; markers of v3 count" 'chose "2 7 9"'
given_number_ends() { vet tester "$1"; check "$2" 'chose "" && grep -qF "::notice::" <<<"$output"'; }
vet tester 9
check "only the given pull request" 'chose 9'
vet tester 7
check "a given pull request is judged again" 'chose 7'
given_number_ends 3 "a given draft is left alone"
given_number_ends 4 "a given pull request into another branch is left alone"
given_number_ends 5 "a given Dependabot pull request is left alone"
given_number_ends 6 "a given closed pull request is left alone"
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
    comments: [{ author: "$bot", body: "See <!-- routine:tester item:pr#40 rev:${sha_a:0:12} -->" }]
$(for n in 11 12 13 14; do echo "  - { number: $n, head: h$n, base: develop, sha: $sha_a }"; done)
YAML
vet tester
check "a verdict counts only for its commit, its pull request and from the routine; at most five" 'chose "2 3 4 11 12"'
yq -i '.limits.items_per_run = 2' "$world/tmp/routines-config.yml"
vet tester
check "the project's lower limit counts" 'chose "2 3"'
yq -i '.limits.items_per_run = 50' "$world/tmp/routines-config.yml"
vet tester
check "a project cannot raise the limit of the policy" 'chose "2 3 4 11 12"'

echo "== vet-prs: finished pull requests"
new_world tester
# A finished pull request; $1 changes it.
finished_pr() {
  : > "$FAKE_GITHUB/changes"
  yq "$1" <<YAML | given_github
labels: [ready-to-merge]
pull_requests:
  - number: 7
    head: ann/a
    base: develop
    sha: $sha_a
    labels: ["test:passed", "review:ok"]
    comments: [{ author: "$bot", body: "<!-- routine:tester item:pr#7 rev:${sha_a:0:12} -->" }]
    reviews: [{ author: "$bot", body: "<!-- routine:reviewer item:pr#7 rev:${sha_a:0:12} -->" }]
    checks: [{ name: tests }, { name: docs, conclusion: skipped }]
    suites: [{ app: github-actions }]
    statuses: [{ context: external, state: success }]
YAML
  MERGEABLE_WAIT=0 run_kit ready-to-merge.sh
}
pr='.pull_requests[0]'
labelled() { gh pr view 7 --json labels --jq '[.labels[].name] | contains(["ready-to-merge"])'; }
is_finished() { finished_pr "$2"; check "$1" '[ "$status" = 0 ] && [ "$(labelled)" = true ]'; }
# Not finished: the label is not set, and removed when the pull request already had it.
not_finished() {
  finished_pr "$2"
  check "not finished: $1" '[ "$status" = 0 ] && [ -z "$(github_changes)" ] && grep -q "^- #7 not finished: " <<<"$output"'
  finished_pr "$2 | $pr.labels += [\"ready-to-merge\"]"
  check "  and it loses the label" '[ "$status" = 0 ] && [ "$(labelled)" = false ]'
}
is_finished "all conditions met: gets the label" .
check "only that label changes" '[ "$(github_changes | jq -c "[.change, .add_labels, .remove_labels]")" = "[\"pr edit\",[\"ready-to-merge\"],[]]" ]'
is_finished "still finished: keeps the label" "$pr.labels += [\"ready-to-merge\"]"
check "without any change" '[ -z "$(github_changes)" ]'
is_finished "no CI at all counts as green" "del($pr.checks, $pr.suites, $pr.statuses)"
is_finished "a suite that another app never starts is ignored" "$pr.suites += [{\"app\": \"some-app\", \"status\": \"queued\"}]"
is_finished "verdicts written by v3 count" "$pr.comments[0].body |= sub(\"routine:tester\", \"routine:tester-prs\") | $pr.reviews[0].body |= sub(\"routine:reviewer\", \"routine:reviewer-prs\")"
not_finished "a draft" "$pr.draft = true"
not_finished "into another branch" "$pr.base = \"master\""
not_finished "conflicts" "$pr.mergeable = false"
not_finished "GitHub does not say if there are conflicts" "$pr.mergeable = null"
not_finished "no verdict of the tester" "$pr.labels -= [\"test:passed\"]"
not_finished "the tester rejected it" "$pr.labels += [\"test:failed\"]"
not_finished "the tester passed an older commit" "$pr.comments = []"
not_finished "no verdict of the reviewer" "$pr.labels -= [\"review:ok\"]"
not_finished "the reviewer rejected it" "$pr.labels += [\"review:changes\"]"
not_finished "the reviewer passed an older commit" "$pr.reviews = []"
not_finished "new commits" "$pr.sha = \"$sha_b\""
not_finished "someone else wrote the marker" "$pr.comments[0].author = \"mallory\""
not_finished "a failed check" "$pr.checks[0].conclusion = \"failure\""
not_finished "a cancelled check" "$pr.checks[0].conclusion = \"cancelled\""
not_finished "a check that is still running" "$pr.checks[0].status = \"in_progress\""
not_finished "a workflow that waits to start" "$pr.checks = [] | $pr.suites[0].status = \"queued\""
not_finished "a workflow that waits for approval" "$pr.checks = [] | $pr.suites[0].conclusion = \"action_required\""
not_finished "a failed commit status" "$pr.statuses[0].state = \"failure\""
not_finished "a pending commit status" "$pr.statuses[0].state = \"pending\""

finished_pr "$pr.labels += [\"ready-to-merge\"] | .pull_requests += [$pr | .number = 8 | .head = \"b\" | .labels = [\"test:passed\", \"review:ok\"]]"
check "each pull request is decided on its own" '[ "$(github_changes)" = "" ] && grep -q "^- #7 finished" <<<"$output" && grep -q "^- #8 not finished" <<<"$output"'

# GitHub does not answer one question.
mkdir "$world/bin"
cat > "$world/bin/gh" <<'GH'
#!/usr/bin/env bash
if [[ "$*" == *"$GITHUB_IS_DOWN_FOR"* ]]; then echo "HTTP 502" >&2; exit 1; fi
exec "$KIT/tests/fake-github/gh" "$@"
GH
chmod +x "$world/bin/gh"
for question in /comments /reviews /check-runs /check-suites /status /pulls/7; do
  PATH="$world/bin:$PATH" GITHUB_IS_DOWN_FOR="$question" finished_pr "$pr.labels += [\"ready-to-merge\"]"
  check "no answer about $question: loses the label and the job fails" '[ "$status" != 0 ] && [ "$(labelled)" = false ]'
done
