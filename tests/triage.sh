#!/usr/bin/env bash
# Which issues the triager leaves alone because they only group others (scripts/grouping-issues.sh), and
# what it is told about them. Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets project and output

grouping() {
  : > "$world/out"
  GITHUB_OUTPUT="$world/out" run_kit grouping-issues.sh
}

echo "== triage: issues that only group others"
new_world triager
given_github <<'YAML'
issues:
  - { number: 1, title: Open part }
  - { number: 2, title: Closed part, state: closed }
  - { number: 3, title: Parent, sub_issues: [1, 2] }
  - { number: 4, title: All parts are done, sub_issues: [2] }
  - { number: 5, title: Map, labels: ["Wayfinder:Map"] }
  - { number: 6, title: Closed parent, state: closed, sub_issues: [1] }
YAML
grouping
check "parents with an open sub-issue and planning maps, nothing else" '[ "$status" = 0 ] && [ "$(result issues)" = "3 5" ]'
check "it changes nothing" '[ -z "$(github_changes)" ]'
yq -i '.labels.planning_map = ""' "$world/tmp/routines-config.yml"
grouping
check "a project without a label for maps has only parents" '[ "$status" = 0 ] && [ "$(result issues)" = 3 ]'
given_github <<'YAML'
issues:
  - { number: 1, title: Open part }
YAML
grouping
check "none: the list is empty" '[ "$status" = 0 ] && [ -z "$(result issues)" ]'

echo "== triage: what the triager is told"
prompt_with() { (cd "$project" && ROLE="$1" GROUPING_ISSUES="$2" bash "$KIT/scripts/build-prompt.sh"); }
check "the prompt lists them" 'prompt_with triager "3 5" | grep -qxF "#3 #5"'
check "also when the run is for a given issue" 'NUMBER=3 prompt_with triager "3 5" | grep -qxF "#3 #5"'
check "without any there is no list" '! prompt_with triager "" | grep -q "^## Issues to leave alone"'
action="$KIT/.github/actions/run-role/action.yml"
check "only the triager looks for them, and they reach the prompt" '[ "$(yq -r ".runs.steps[] | select(.id == \"grouping\") | .if" "$action")" = "inputs.role == '"'triager'"'" ] &&
  [ "$(yq -r ".runs.steps[] | select(.id == \"build\") | .env.GROUPING_ISSUES" "$action")" = "\${{ steps.grouping.outputs.issues }}" ]'
