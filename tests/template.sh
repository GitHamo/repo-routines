#!/usr/bin/env bash
# The project's own workflow (bootstrap/templates/routines.yml): new commits or a draft remove
# ready-to-merge at once. Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets project

template="$KIT/bootstrap/templates/routines.yml"
job='.jobs.outdated-label'

echo "== template: new commits remove ready-to-merge"
new_world tester
given_github <<'YAML'
pull_requests:
  - { number: 7, head: a, base: develop, labels: ["review:ok", ready-to-merge] }
  - { number: 8, head: b, base: develop, labels: ["review:ok", Mergeable] }
YAML
# Runs the job's script as GitHub would, for pull request $1 with the JSON list of labels $2.
run_job() {
  status=0
  output="$(cd "$project" && PR="$1" LABELS="$2" GH_REPO="$GITHUB_REPOSITORY" GH_TOKEN=fake \
    bash -eo pipefail -c "$(yq -r "$job.steps[-1].run" "$template")" 2>&1)" || status=$?
}
run_job 7 '["review:ok"]'
check "nothing changes without the label" '[ "$status" = 0 ] && [ -z "$(github_changes)" ]'
run_job 7 '["review:ok","ready-to-merge"]'
check "the label is removed, and only that one" '[ "$status" = 0 ] && [ "$(github_changes | jq -c "[.number, .add_labels, .remove_labels]")" = "[7,[],[\"ready-to-merge\"]]" ]'
yq -i '.labels.ready_to_merge = "Mergeable"' "$project/.routines/config.yml"
: > "$FAKE_GITHUB/changes"
run_job 8 '["review:ok","Mergeable"]'
check "under the project's own name for it" '[ "$status" = 0 ] && [ "$(github_changes | jq -c .remove_labels)" = "[\"Mergeable\"]" ]'
check "it starts on new commits and on a change to draft, also with conflicts" '[ "$(yq -o=json -I0 ".on.pull_request_target.types" "$template")" = "[\"synchronize\",\"converted_to_draft\"]" ]'
check "it never checks out the pull request's code" '[ "$(yq "[$job.steps[] | select(.uses) | .with | has(\"ref\") or has(\"repository\")] | any" "$template")" = false ]'
check "it can only write pull requests" '[ "$(yq -o=json -I0 "$job.permissions | with_entries(select(.value == \"write\")) | keys" "$template")" = "[\"pull-requests\"]" ]'
check "a pull request event starts no routine" '[ "$(yq -r .jobs.pick.if "$template")" = "github.event_name != '\''pull_request_target'\''" ]'
