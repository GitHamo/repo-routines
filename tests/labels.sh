#!/usr/bin/env bash
# Label sync: what scripts/sync-labels.sh creates, renames and leaves alone.
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets project and output

made() { github_changes | jq -r 'select(.change == "label create") | .name'; }
configure() { yq -i "$1" "$project/.routines/config.yml"; }

echo "== labels: a project that moves from v3"
new_world triager
given_github <<'YAML'
labels: [wontfix, "Size:S"]
issues:
  - { number: 1, title: Confirmed, labels: [verified] }
  - { number: 2, title: Question, labels: [needs-human] }
YAML
run_kit sync-labels.sh
check "label sync succeeds" '[ "$status" = 0 ]'
check "the new labels are created" '[ "$(made | grep -xE "ready-for-human|ready-to-merge" | sort | paste -sd " ")" = "ready-for-human ready-to-merge" ]'
check "existing labels are left alone, whatever their case" '! made | grep -qixE "wontfix|size:S"'
check "the queue is a status, not a label" '! made | grep -qxE "|shortlist|todo"'
check "a renamed label keeps its issues" '[ "$(gh issue list --json number,labels --jq "sort_by(.number) | .[] | \"\(.number) \(.labels[0].name)\"")" = "$(printf "1 ready-for-agent\n2 needs-decision")" ]'

echo "== labels: a config that still has a shortlist"
: > "$FAKE_GITHUB/changes"
configure '.labels.shortlist = "shortlist"'
run_kit sync-labels.sh
check "the sync succeeds and creates no label for it" '[ "$status" = 0 ] && [ -z "$(github_changes)" ]'
configure 'del(.labels.shortlist)'

: > "$FAKE_GITHUB/changes"
configure '.labels.blocked = null'
run_kit sync-labels.sh
check "a setting without a value creates no label" '[ "$status" = 0 ] && [ -z "$(github_changes)" ]'
configure 'del(.labels.blocked)'

echo "== labels: old label settings"
: > "$FAKE_GITHUB/changes"
configure '.labels.human = "ready-for-human"'
run_kit sync-labels.sh
check "an old label setting stops the sync before any change" '[ "$status" != 0 ] && [ -z "$(github_changes)" ] && grep -qF "labels.human -> labels.needs_decision" <<<"$output"'
