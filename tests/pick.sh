#!/usr/bin/env bash
# Which issue is picked, and why others are left out (scripts/pick-issue.sh). Sourced by scripts/selftest.sh.
# In the fixture project the label for ready issues is ready-for-agent.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

pick() { : > "$world/out"; : > "$FAKE_GITHUB/changes"; NUMBER="${1:-}" GITHUB_OUTPUT="$world/out" run_kit pick-issue.sh; }
# The pick is $1 ("" = none); picking never changes anything on GitHub.
picked() { [ "$status" = 0 ] && grep -qx "issue=$1" "$world/out" && [ -z "$(github_changes)" ]; }
says() { grep -qxF -- "$1" <<<"$output"; }
# picks WHAT NUMBER ISSUES: among these issues (YAML list items) this one is picked.
picks() { given_github <<<"issues:"$'\n'"$3"; want="$2"; pick; check "$1" 'picked "$want"'; }

echo "== pick: the order"
new_world planner
picks "Todo before size" 3 '
  - { number: 2, labels: [ready-for-agent, "size:S", "type:bug"] }
  - { number: 3, labels: [ready-for-agent, "size:M"], status: Todo }'
picks "size before bug" 3 '
  - { number: 2, labels: [ready-for-agent, "size:M", "type:bug"] }
  - { number: 3, labels: [ready-for-agent, "size:S"] }'
picks "a bug before the number of issues waiting behind" 3 '
  - { number: 2, labels: [ready-for-agent, "size:S"] }
  - { number: 3, labels: [ready-for-agent, "size:S", "type:bug"] }
  - { number: 4, blocked_by: [2] }'
picks "more issues waiting behind, at any depth, before age" 3 '
  - { number: 2, labels: [ready-for-agent, "size:S"] }
  - { number: 3, labels: [ready-for-agent, "size:S"] }
  - { number: 4, blocked_by: [2] }
  - { number: 5, blocked_by: [3] }
  - { number: 6, blocked_by: [5] }'
picks "then the oldest" 3 '
  - { number: 2, labels: [ready-for-agent, "size:S"], created_at: 2026-02-02T00:00:00Z }
  - { number: 3, labels: [ready-for-agent, "size:S"], created_at: 2026-02-01T00:00:00Z }'

echo "== pick: a blocker takes the rank of what waits behind it"
picks "the best rank, at any depth" 2 '
  - { number: 2, labels: [ready-for-agent, "size:M"] }
  - { number: 3, labels: [ready-for-agent, "size:M"], blocked_by: [2] }
  - { number: 4, labels: [ready-for-agent, "size:S", "type:bug"], blocked_by: [3] }
  - { number: 5, labels: [ready-for-agent, "size:S"], created_at: 2025-01-01T00:00:00Z }
  - { number: 6, blocked_by: [5] }
  - { number: 7, blocked_by: [5] }
  - { number: 8, blocked_by: [5] }'
check "and the report says so" 'says "Picked #2: size M, 2 issues wait behind it, ranks as #4." && says "Next in line: #5."'
picks "also through an issue that is not ready" 2 '
  - { number: 2, labels: [ready-for-agent, "size:M"] }
  - { number: 3, blocked_by: [2] }
  - { number: 4, labels: [ready-for-agent, "size:M"], status: Todo, blocked_by: [3] }
  - { number: 5, labels: [ready-for-agent, "size:S"] }'
picks "but not of an issue that waits for more than a blocker" 5 '
  - { number: 2, labels: [ready-for-agent, "size:M"] }
  - { number: 3, labels: [ready-for-agent, "size:S", needs-decision], blocked_by: [2] }
  - { number: 4, labels: ["size:S"], status: Todo, blocked_by: [2] }
  - { number: 5, labels: [ready-for-agent, "size:S"] }'
picks "an issue in Todo lifts its blocker, also when it cannot be picked itself" 2 '
  - { number: 2, labels: [ready-for-agent, "size:M"] }
  - { number: 3, blocked_by: [2] }
  - { number: 4, labels: [ready-for-agent, "size:L", needs-decision], status: Todo, blocked_by: [3] }
  - { number: 5, labels: [ready-for-agent, "size:S", "type:bug"] }'
check "and the report says so" 'says "Picked #2: size M, 2 issues wait behind it, goes first for #4 in Todo."'
picks "a blocker in Todo keeps the better size of what waits behind it, also when that is not in Todo" 2 '
  - { number: 2, labels: [ready-for-agent, "size:M"], status: Todo }
  - { number: 3, labels: [ready-for-agent, "size:S"], blocked_by: [2] }
  - { number: 4, labels: [ready-for-agent, "size:M"], blocked_by: [2], status: Todo }
  - { number: 5, labels: [ready-for-agent, "size:S"], status: Todo, created_at: 2025-01-01T00:00:00Z }'
check "and the report says so" 'says "Picked #2: in Todo, size M, 2 issues wait behind it, ranks as #3."'
picks "it lifts only that far: size still decides in Todo" 5 '
  - { number: 2, labels: [ready-for-agent, "size:M"] }
  - { number: 4, labels: [ready-for-agent, "size:S", ready-for-human], status: Todo, blocked_by: [2] }
  - { number: 5, labels: [ready-for-agent, "size:S"], status: Todo }'
picks "a duplicate, wontfix or issue in a circle lifts nothing, also in Todo" 5 '
  - { number: 2, labels: [ready-for-agent, "size:M"] }
  - { number: 3, labels: [ready-for-agent, "size:S", duplicate], status: Todo, blocked_by: [2] }
  - { number: 4, labels: [ready-for-agent, "size:S", wontfix], status: Todo, blocked_by: [2] }
  - { number: 5, labels: [ready-for-agent, "size:S"] }
  - { number: 6, labels: [ready-for-agent, "size:S"], status: Todo, blocked_by: [2, 7] }
  - { number: 7, blocked_by: [6] }'

echo "== pick: who is left out"
others() { given_github <<'YAML'
issues:
  - { number: 1, state: closed, labels: [ready-for-agent, "size:S"] }
  - { number: 2, labels: ["size:S"] }
  - { number: 3, labels: [ready-for-agent] }
  - { number: 4, labels: [ready-for-agent, "size:L"] }
  - { number: 5, labels: [ready-for-agent, "size:S"], blocked_by: [1, 2] }
  - { number: 6, labels: [ready-for-agent, "size:S"] }
  - { number: 7, labels: [ready-for-agent, "size:S"] }
  - { number: 8, labels: [ready-for-agent, "size:S"] }
  - { number: 9, labels: [ready-for-agent, "size:S"], sub_issues: [1, 2] }
  - { number: 10, labels: [ready-for-agent, "size:S", "wayfinder:map"] }
  - { number: 11, labels: [ready-for-agent, "size:S", needs-decision] }
  - { number: 12, labels: [ready-for-agent, "size:S", ready-for-human] }
  - { number: 13, labels: [ready-for-agent, "size:S", in-progress] }
  - { number: 14, labels: [ready-for-agent, "size:S", duplicate] }
  - { number: 15, labels: [ready-for-agent, "size:S", wontfix] }
  - { number: 16, labels: [ready-for-agent, "size:S"], blocked_by: [17] }
  - { number: 17, labels: [ready-for-agent, "size:S"], blocked_by: [18] }
  - { number: 18, blocked_by: [16] }
pull_requests:
  - { number: 30, head: ann/a, base: develop, draft: true, body: "This fixes #6." }
  - { number: 31, head: claude/issue-7, base: develop }
  - { number: 32, head: ann/b, base: develop, closes: [8] }
YAML
}
others
pick
check "without an eligible issue: success, no pick, no changes" 'picked "" && says "No issue can be picked."'
left_out() { line="- #$2: $3"; check "$1" 'says "$line"'; }
left_out "no size" 3 "it has no size yet"
left_out "size L" 4 "size L is too large"
left_out "an open blocker; a closed one does not matter" 5 "blocked by #2"
left_out "an open pull request that says it closes the issue, also a draft" 6 "pull request #30 is open for it"
left_out "a pull request on a routine's branch" 7 "pull request #31 is open for it"
left_out "a pull request linked on GitHub" 8 "pull request #32 is open for it"
left_out "open sub-issues" 9 "it has open sub-issues"
left_out "a planning map" 10 "it is a planning map"
left_out "a question for the owner" 11 "a question waits for the owner"
left_out "human work" 12 "a human does this work"
left_out "a claimed issue" 13 "it is already claimed"
left_out "a duplicate" 14 "it is a duplicate"
left_out "wontfix" 15 "it will not be done"
left_out "a circle of blocking links" 16 "these issues block each other in a circle: #16, #17, #18"
check "the circle is reported once more on its own, and issues that are not ready are counted" 'says "These issues block each other in a circle, so none can start: #16, #17, #18." && says "Open issues that are not ready: 2."'

picks "closed blockers, sub-issues and pull requests do not matter, nor does another repository's issue" 2 '
  - { number: 1, state: closed }
  - { number: 2, labels: [ready-for-agent, needs-triage, "size:S"], blocked_by: [1], sub_issues: [1] }
pull_requests:
  - { number: 9, head: claude/issue-2, base: develop, state: closed, body: "Fixes #2" }
  - { number: 10, head: ann/c, base: develop, body: "Fixes other/project#2, see #2. Prefixes #2" }'
picks "an issue that blocks a circle can be picked" 2 '
  - { number: 2, labels: [ready-for-agent, "size:M"] }
  - { number: 3, labels: [ready-for-agent, "size:S"], blocked_by: [2, 4] }
  - { number: 4, labels: [ready-for-agent, "size:S"], blocked_by: [3] }'
picks "no issues at all" "" '
  - { number: 1, state: closed }'

echo "== pick: a given issue"
given_github <<'YAML'
issues:
  - { number: 2, labels: [ready-for-agent, "size:S"], status: Todo }
  - { number: 3, labels: [ready-for-agent, "size:L"] }
  - { number: 4, labels: [ready-for-agent] }
  - { number: 5, labels: [ready-for-agent], blocked_by: [2] }
  - { number: 6, labels: ["size:S"] }
  - { number: 7, labels: [ready-for-agent, needs-decision] }
  - { number: 8, state: closed, labels: [ready-for-agent] }
YAML
pick 3
check "goes before Todo, also at size L" 'picked 3'
pick 4
check "and without a size" 'picked 4'
refused() { given="$2" reason="$3"; pick "$given"; check "$1" 'picked "" && says "- #$given: $reason" && grep -qF "::warning::Nothing was done for the given issue #$given: $reason" <<<"$output"'; }
refused "refused when it is blocked" 5 "blocked by #2"
refused "refused when it is not ready" 6 "not ready"
refused "refused when a question waits for the owner" 7 "a question waits for the owner"
refused "refused when it is closed" 8 "it is not an open issue"

# GitHub does not answer one question.
mkdir "$world/bin"
cat > "$world/bin/gh" <<'GH'
#!/usr/bin/env bash
if [[ "$*" == *"$GITHUB_IS_DOWN_FOR"* ]]; then echo "HTTP 502" >&2; exit 1; fi
exec "$KIT/tests/fake-github/gh" "$@"
GH
chmod +x "$world/bin/gh"
others
for question in "state=open" /blocked_by /sub_issues "pr list"; do
  PATH="$world/bin:$PATH" GITHUB_IS_DOWN_FOR="$question" pick
  check "no answer about $question: no pick and the run fails" '[ "$status" != 0 ] && ! grep -q "^issue=" "$world/out"'
done
