#!/usr/bin/env bash
# A fresh install (bootstrap/install.sh): what a project without anything in it gets, and that the kit's own
# scripts accept it. Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world and remote

echo "== install: into an empty project"
new_world triager
given_github <<'YAML'
labels: [bug, duplicate, wontfix]
YAML
project="$world/empty"
git init --quiet "$project"
# install [KIT_VERSION]
install() { status=0; output="$(cd "$project" && GH_TOKEN=fake bash "$KIT/bootstrap/install.sh" "$@" 2>&1)" || status=$?; }
workflow="$project/.github/workflows/routines.yml"
engine() { yq -r ".jobs.routine | $1" "$workflow"; }

install
check "the installer succeeds" '[ "$status" = 0 ]'
check "it adds the workflow, the config and a folder for overrides, and nothing else" \
  '[ "$(git -C "$project" status --porcelain --untracked-files=all | cut -c4- | sort | paste -sd " ")" = ".github/workflows/routines.yml .routines/config.yml .routines/overrides/.gitkeep" ]'
check "the workflow runs version 4 of the kit" '[ "$(engine .uses)" = "GitHamo/repo-routines/.github/workflows/run-role.yml@v4" ]'
check "the engine takes its scripts and roles from version 4 too" '[ "$(yq -r ".on.workflow_call.inputs.kit_version.default" "$KIT/.github/workflows/run-role.yml")" = v4 ]'
check "nothing is left to fill in by the installer" '! grep -rn "__[A-Z_]*__" "$project/.github" "$project/.routines"'
check "every label of the kit exists" '[ -z "$(comm -23 <(yq -r ".labels | del(.planning_map) | .[]" "$KIT/defaults.yml" | tr -d "\r" | sort) <(gh label list --limit 500 --json name --jq ".[].name" | sort))" ]'

while IFS= read -r routine; do
  : > "$world/out"
  REQUESTED="$routine" GITHUB_OUTPUT="$world/out" run_kit start-run.sh
  check "$routine starts with the new config" '[ "$status" = 0 ] && [ "$(result routine)" = "$routine" ]'
done < <(yq -r '.routines | keys | .[]' "$KIT/contracts/routines.yml" | tr -d '\r')

echo "== install: again, and another version"
echo "# mine" >> "$project/.routines/config.yml"
: > "$FAKE_GITHUB/changes"
install
check "a second install keeps your files and labels" '[ "$status" = 0 ] && grep -qx "# mine" "$project/.routines/config.yml" && [ -z "$(github_changes)" ]'
rm "$workflow"
install v4.0.0
check "with an exact version, the engine and its scripts have that version" '[ "$(engine .uses | cut -d @ -f 2) $(engine .with.kit_version)" = "v4.0.0 v4.0.0" ]'
sed -i '/kit_version:/d' "$workflow"
cp "$workflow" "$world/kept.yml"
install v4.0.0
check "a workflow that exists is never changed, also with an exact version" '[ "$status" = 0 ] && cmp -s "$workflow" "$world/kept.yml"'
