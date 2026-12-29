#!/usr/bin/env bash
# The start of a run: which routine scripts/start-run.sh starts, ends without changes, or refuses.
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

# start NAME [NUMBER]
start() { : > "$world/out"; REQUESTED="$1" NUMBER="${2:-}" GITHUB_OUTPUT="$world/out" run_kit start-run.sh; }
starts() { [ "$status" = 0 ] && [ "$(result routine)" = "$1" ] && [ "$(result number)" = "${2:-}" ]; }
ends_without_changes() { [ "$status" = 0 ] && [ -z "$(result routine)" ]; }
stops() { [ "$status" != 0 ] && [ -z "$(result routine)" ] && grep -qF "::error::" <<<"$output" && grep -qF -- "$1" <<<"$output"; }

echo "== start: routines by name"
new_world triager
set_config() { yq -i "$1" "$project/.routines/config.yml"; }
set_config 'del(.routines_enabled)'
for name in audit-codebase triage-issues resolve-issue revise-pr vet-prs prune-branches labels; do
  start "$name"
  check "$name starts" 'starts "$name"'
done
mkdir -p "$world/kit"
cp -R "$KIT/scripts" "$KIT/contracts" "$KIT/defaults.yml" "$world/kit/"
yq -i '.routines.vet-prs.built = false' "$world/kit/contracts/routines.yml"
KIT="$world/kit" start vet-prs
check "a routine that is not built yet stops" 'stops vet-prs && grep -qF "not built yet" <<<"$output"'

echo "== start: names of v3"
while read -r old new; do
  start "$old"
  check "$old starts $new" 'starts "$new"'
done <<'NAMES'
auditor audit-codebase
triager triage-issues
fixer resolve-issue
tester vet-prs
reviewer revise-pr
cleaner prune-branches
NAMES
start planner
check "planner ends successfully without doing anything" 'ends_without_changes && grep -qF "::notice::" <<<"$output"'

echo "== start: unknown names"
for name in nonsense implementer tester-prs triage "" "triage-issues labels" '.*'; do
  start "$name"
  check "'$name' is refused" 'stops "Unknown routine"'
done

echo "== start: a given number"
start triage-issues 12
check "triage-issues takes an issue" 'starts triage-issues 12'
start triager 12
check "a v3 name takes one too" 'starts triage-issues 12'
start resolve-issue 12
check "resolve-issue takes an issue" 'starts resolve-issue 12'
start vet-prs 12
check "vet-prs takes a pull request" 'starts vet-prs 12'
start revise-pr 12
check "revise-pr takes one too" 'starts revise-pr 12'
for number in 0 -1 '#12' '12 13' abc $'12\nroutine=labels'; do
  start triage-issues "$number"
  check "$(printf '%q' "$number") is not a number of an issue" 'stops "number"'
done
for name in audit-codebase prune-branches labels; do
  start "$name" 12
  check "$name takes no number" 'stops "takes no"'
done

echo "== start: routines a project enables"
set_config '.routines_enabled = ["triage-issues"]'
start triage-issues
check "an enabled routine starts" 'starts triage-issues'
for name in audit-codebase cleaner vet-prs; do
  start "$name"
  check "$name is not enabled: it ends without changes and says so" 'ends_without_changes && grep -qF "not in routines_enabled" <<<"$output"'
done
start labels
check "the label sync needs no enabling" 'starts labels'
for value in '"triage-issues"' null; do
  set_config ".routines_enabled = $value"
  start triage-issues
  check "routines_enabled: $value is not a list and stops the run" 'stops "must be a list"'
done
set_config '.routines_enabled = ["triage"]'
start triage-issues
check "a misspelled routine in the config stops the run" 'stops "triage"'
set_config '.routines_enabled = ["triager"]'
start triage-issues
check "a role in routines_enabled stops the run and names the routine" 'stops "triager -> triage-issues"'
set_config 'del(.routines_enabled) | .roles_enabled = ["triager"]'
start triage-issues
check "the old setting roles_enabled stops the run and names the new one" 'stops "roles_enabled -> routines_enabled"'
