#!/usr/bin/env bash
# The policy check itself: scripts/check-policies.sh accepts the kit and notices each kind of mistake.
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; selftest.sh sets KIT and work

kit_copy="$work/kit"
fresh_kit() {
  rm -rf "$kit_copy"
  mkdir "$kit_copy"
  cp -R "$KIT/.github" "$KIT/contracts" "$KIT/policies" "$KIT/roles" "$KIT/scripts" "$KIT/defaults.yml" "$kit_copy/"
}
change() { yq -i "$2" "$kit_copy/$1"; }
workflow=.github/workflows/run-role.yml
check_kit() { status=0; output="$(KIT="$kit_copy" bash "$kit_copy/scripts/check-policies.sh" 2>&1)" || status=$?; }
complains() { check_kit; [ "$status" != 0 ] && grep "^FAIL" <<<"$output" | grep -qF -- "$1"; }

echo "== policies: one session per routine"
fresh_kit
check_kit
check "the kit passes" '[ "$status" = 0 ]'
change "$workflow" '.jobs.triager.permissions.contents = "write"'
check "more permissions than the role's policy" 'complains "triager: job permissions"'
fresh_kit
change "$workflow" '.jobs.triager.timeout-minutes = 80'
check "a session of more than 55 minutes" 'complains "triager: must be limited to 55 minutes"'
fresh_kit
change "$workflow" 'del(.jobs.triager.timeout-minutes)'
check "a session without a limit" 'complains "triager: must be limited to 55 minutes"'
fresh_kit
change "$workflow" '.jobs.triager.steps[-1].timeout-minutes = 55'
check "a session that may take longer than the run has left" 'complains "triager: must not get more time"'
fresh_kit
change "$workflow" 'del(.jobs.triager.steps[] | select(.id == "time") | .env.DEADLINE)'
check "also when it does not know when the run ends" 'complains "triager: must not get more time"'
fresh_kit
change "$workflow" '.jobs.triager.steps += [.jobs.auditor.steps[-1]]'
check "two sessions in one job" 'complains "triager: runs 2 sessions"'
fresh_kit
change "$workflow" '.jobs.triager.steps[-1].with.role = "fixer"'
check "an unknown role" 'complains "unknown role"'
fresh_kit
change "$workflow" 'del(.jobs.triager.steps[-1].with.number)'
check "a given number that does not reach the session" 'complains "triager: does not pass on the number"'
fresh_kit
change "$workflow" '.jobs.triager.if = "always()"'
check "a session that belongs to no routine" 'complains "triager: belongs to no routine"'
fresh_kit
change "$workflow" 'del(.jobs.triager)'
check "a built routine without its session" 'complains "triage-issues:"'
fresh_kit
change contracts/routines.yml '.routines.triage-issues.built = false'
check "a session of a routine that is not built" 'complains "triage-issues:"'
fresh_kit
change contracts/routines.yml '.routines.vet-prs.roles = ["tester", "checker"]'
check "a routine that names an unknown role" 'complains "vet-prs: unknown role"'
fresh_kit
change defaults.yml '.routines_enabled -= ["vet-prs"]'
check "a routine missing from the defaults" 'complains "defaults.yml routines_enabled"'

fresh_kit
sed -i 's/^description: .*/description: one: two/' "$kit_copy/.github/actions/run-role/action.yml"
check "an action that is not valid YAML" 'complains "actions/run-role/action.yml: is not valid YAML"'
fresh_kit
sed -i "s/format('{0}', steps.prs.outputs.count)/steps.prs.outputs.count/" "$kit_copy/.github/actions/run-role/action.yml"
check "an output of a step that may be skipped, compared with 0: GitHub reads a missing one as 0" 'complains "actions/run-role/action.yml: compares"'
fresh_kit
change contracts/routines.yml '.routines.revise-pr.rounds = 2'
check "routines that count rounds differently" 'complains "must allow the same number"'

echo "== policies: the order of roles in a routine"
fresh_kit
change contracts/routines.yml '.routines.vet-prs.roles = ["reviewer", "tester"]'
check "another order" 'complains "vet-prs: calls tester reviewer, agreed is reviewer tester"'
fresh_kit
change "$workflow" '.jobs.reviewer.needs = "start"'
check "a session that does not wait for the one before it" 'complains "reviewer: must need tester"'
fresh_kit
change contracts/routines.yml '.routines.resolve-issue.rounds = 4'
check "fewer rounds than agreed" 'complains "resolve-issue: calls"'
fresh_kit
change "$workflow" '.jobs.implementer-2.needs -= ["reviewer"]'
check "a round that does not wait for the one before it" 'complains "implementer-2: must need reviewer"'
