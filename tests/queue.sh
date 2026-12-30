#!/usr/bin/env bash
# What scripts/fill-todo.sh moves between Backlog and Todo, and what a pick makes of it. Sourced by scripts/selftest.sh.
# In the fixture project the label for ready issues is ready-for-agent.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

fill() { : > "$FAKE_GITHUB/changes"; NUMBER="${1:-}" run_kit fill-todo.sh; }
queue_pick() { : > "$world/out"; NUMBER="${1:-}" GITHUB_OUTPUT="$world/out" run_kit pick-issue.sh; }
# The status changes, in order: "3 Todo, 4 Backlog".
moved() { github_changes | jq -r 'select(.change == "issue status") | "\(.number) \(.status)"' | paste -sd , - | sed 's/,/, /g'; }
moves() { [ "$status" = 0 ] && [ "$(moved)" = "$1" ]; }
queue_config() { yq -i "$1" "$(sed -n 's/^ROUTINES_CONFIG=//p' "$world/env")"; }

echo "== queue: filling it"
new_world planner
given_github <<'YAML'
issues:
  - { number: 1, status: Todo, labels: [ready-for-agent, "size:S"] }
  - { number: 2, labels: [ready-for-agent, "size:M"] }
  - { number: 3, labels: [ready-for-agent, "size:S"] }
  - { number: 4, labels: [ready-for-agent, "size:S", "type:bug"] }
  - { number: 5, labels: [ready-for-agent, "size:M", "type:bug"] }
  - { number: 6, labels: [ready-for-agent, "size:L"] }
  - { number: 7, labels: ["size:S"] }
  - { number: 8, labels: [ready-for-agent, "size:S"], blocked_by: [2] }
  - { number: 9, labels: [ready-for-agent, "size:S"], status: In progress }
YAML
fill
check "up to 4, in the order of the pick (#2 ranks as #8, which it blocks), and only what could be picked" 'moves "4 Todo, 2 Todo, 3 Todo"'
fill
check "a full queue stays as it is" 'moves ""'

given_github <<'YAML'
issues:
  - { number: 1, status: Todo }
  - { number: 2, status: Todo, labels: [ready-for-agent, "size:S"], blocked_by: [1] }
  - { number: 3, status: Todo, labels: [ready-for-agent, "size:S", needs-decision] }
  - { number: 4, status: Todo, state: closed }
  - { number: 5, labels: [ready-for-agent, "size:S"] }
  - { number: 6, labels: [ready-for-agent, "size:S"] }
YAML
fill
check "issues that cannot be picked count and stay, closed ones do not count" 'moves "5 Todo"'
queue_pick
check "Todo is picked first" 'grep -qx issue=5 "$world/out"'

given_github <<'YAML'
issues:
  - { number: 1, status: Todo, labels: [needs-decision] }
  - { number: 2, status: Todo }
  - { number: 3, status: Todo }
  - { number: 4, status: Todo }
  - { number: 5, status: Todo }
  - { number: 6, labels: [ready-for-agent, "size:M"] }
YAML
fill
check "the owner may put more in it" 'moves ""'
queue_pick
check "when nothing in Todo can be picked, the backlog is next" 'grep -qx issue=6 "$world/out"'

echo "== queue: a theme"
given_github <<'YAML'
issues:
  - { number: 1, status: Todo, labels: [ready-for-agent, "size:S"], milestone: 7 }
  - { number: 2, labels: [ready-for-agent, "size:S", "type:bug"] }
  - { number: 3, labels: [ready-for-agent, "size:M"], milestone: 7 }
  - { number: 4, labels: [ready-for-agent, "size:S"], milestone: 8 }
  - { number: 5, labels: [ready-for-agent, "size:M"] }
  - { number: 10, sub_issues: [2, 5] }
YAML
fill
check "the same milestone first; then the best one, and what has its parent" 'moves "3 Todo, 2 Todo, 5 Todo"'

echo "== queue: settings and other runs"
backlog() { given_github <<<'issues: [{ number: 1, labels: [ready-for-agent, "size:S"] }, { number: 2, labels: [ready-for-agent, "size:S"] }]'; }
backlog
fill 1
check "a run for a given issue leaves it alone" 'moves ""'
queue_config '.limits.todo_size = 1'
fill
check "the size is a setting" 'moves "1 Todo"'
backlog
queue_config '.limits.todo_size = 0'
fill
check "0 fills nothing" 'moves ""'
queue_config '.limits.todo_size = "many"'
fill
check "anything else stops the run" '[ "$status" != 0 ] && [ -z "$(github_changes)" ] && grep -qF "limits.todo_size must be" <<<"$output"'
queue_config '.limits.todo_size = 4'
given_github <<<'issues: [{ number: 1, status: null, labels: [ready-for-agent, "size:S"] }]'
fill
check "without statuses on GitHub: a notice, no failure" 'moves "" && grep -qF "::notice::GitHub gives no issue statuses" <<<"$output"'
queue_pick
check "and the pick still works" 'grep -qx issue=1 "$world/out"'

echo "== queue: postponed by the owner"
note() { printf '{ author: "%s", created_at: %s, body: "%s: x\\n\\n<!-- routine:planner item:issue#%s rev:x -->" }' "${4:-github-actions[bot]}" "$3" "$2" "$1"; }
given_github <<YAML
issues:
  - { number: 1, status: Todo, labels: [ready-for-agent, "size:S"], comments: [{ body: Not now, created_at: 2026-03-01T00:00:00Z }, $(note 1 Postponed 2026-03-02T00:00:00Z)] }
  - { number: 2, labels: [ready-for-agent, "size:S"], comments: [{ body: Later, created_at: 2026-03-01T00:00:00Z }, $(note 2 Postponed 2026-03-02T00:00:00Z)] }
  - { number: 3, labels: [ready-for-agent, "size:M"] }
YAML
fill
check "it leaves Todo and does not come back" 'moves "1 Backlog, 3 Todo"'
check "the planner's comment keeps its text and gets a marker" '[ "$(gh issue view 1 --json comments --jq ".comments[1].body" | grep -cE "^(Postponed: x|<!-- routine:planner item:issue#1 rev:x -->|<!-- routine:fill-todo item:issue#1 rev:comment-1002 -->)$")" = 3 ]'
fill
check "the next run changes nothing" 'moves "" && [ -z "$(github_changes)" ]'
queue_pick
check "it is not picked, and the report says why" 'grep -qx issue=3 "$world/out" && grep -qxF -- "- #1: the owner postponed it" <<<"$output"'
queue_pick 1
check "unless the owner gives it" 'grep -qx issue=1 "$world/out"'
gh api --method PATCH "repos/example/project/issues/1" --raw-field status=Todo > /dev/null
fill
check "the owner moves it to Todo: it stays there" 'moves ""'
queue_pick
check "and is picked" 'grep -qx issue=1 "$world/out"'

given_github <<YAML
issues:
  - { number: 1, status: Todo, labels: [ready-for-agent, "size:S"], comments: [{ body: Not now, author: ann, created_at: 2026-03-01T00:00:00Z }, $(note 1 Postponed 2026-03-02T00:00:00Z)] }
  - { number: 2, status: Todo, labels: [ready-for-agent, "size:S"], comments: [{ body: Not now, created_at: 2026-03-01T00:00:00Z }, $(note 2 Postponed 2026-03-02T00:00:00Z ann)] }
  - { number: 3, labels: [ready-for-agent, "size:S"], comments: [{ body: Not now, created_at: 2026-03-01T00:00:00Z }, $(note 3 Postponed 2026-03-02T00:00:00Z), { body: Go on, created_at: 2026-03-03T00:00:00Z }, $(note 3 Continued 2026-03-04T00:00:00Z)] }
  - { number: 4, status: Todo, comments: [{ body: Not now, created_at: 2026-03-01T00:00:00Z }, $(note 4 Postponed 2026-03-02T00:00:00Z)] }
YAML
fill
check "a stranger postpones nothing, the owner can go on, and an issue that is not ready can be postponed" 'moves "4 Backlog, 3 Todo"'

echo "== queue: GitHub refuses"
mkdir -p "$world/bin"
cat > "$world/bin/gh" <<'GH'
#!/usr/bin/env bash
if [[ "$*" == *"$GITHUB_IS_DOWN_FOR"* ]]; then echo "HTTP 403" >&2; exit 1; fi
exec "$KIT/tests/fake-github/gh" "$@"
GH
chmod +x "$world/bin/gh"
backlog
PATH="$world/bin:$PATH" GITHUB_IS_DOWN_FOR="status=" fill
check "a status that cannot be changed is a warning, once" 'moves "" && [ "$(grep -c "::warning::" <<<"$output")" = 1 ]'
PATH="$world/bin:$PATH" GITHUB_IS_DOWN_FOR="state=open" fill
check "no list of issues: the run fails" '[ "$status" != 0 ] && [ -z "$(github_changes)" ]'
