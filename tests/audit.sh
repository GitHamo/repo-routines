#!/usr/bin/env bash
# The rotating focus of an audit (scripts/audit-focus.sh), and what the auditor is told about it.
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets project and output

configure() { yq -i "$1" "$world/tmp/routines-config.yml"; }   # what read-config.sh merged
description() { gh label list --limit 500 --json name,description --jq '.[] | select(.name == "'"${1:-source:auditor}"'") | .description'; }
# One audit: the focus it gets.
audit() {
  : > "$world/out"
  GITHUB_OUTPUT="$world/out" run_kit audit-focus.sh
  focus="$(result focus)"
}
last_focus() { gh label edit source:auditor --description "$1"; }

echo "== audit: the focus rotates"
new_world auditor
given_github <<'YAML'
labels: ["source:auditor", bug]
YAML
audit
check "the first audit looks for bugs" '[ "$status" = 0 ] && [ "$focus" = bugs ]'
check "the label remembers it, and keeps its own text" 'last_focus "Mine"; audit; [ "$(description)" = "Mine. Last focus: bugs" ]'
audit
check "then code smells and rule violations" '[ "$focus" = code-smells ]'
audit
check "then architecture" '[ "$focus" = architecture ]'
audit
check "then bugs again" '[ "$focus" = bugs ] && [ "$(description)" = "Mine. Last focus: bugs" ]'
check "it changes nothing but that label" '[ "$(github_changes | jq -r "\"\(.change) \(.label)\"" | sort -u)" = "label edit source:auditor" ]'
last_focus "Opened by auditor. Last focus: something else"
audit
check "an unknown last focus starts the rotation again" '[ "$status" = 0 ] && [ "$focus" = bugs ]'
last_focus "$(printf 'x%.0s' {1..100})"
audit
check "a long description stays within the 100 characters GitHub allows" '[ "$(description | tr -d "\n" | wc -c)" -le 100 ] && audit && [ "$focus" = code-smells ]'

echo "== audit: the project's own name for the label"
new_world auditor
given_github <<'YAML'
labels: ["From:Audit"]
YAML
configure '.labels.source_auditor = "from:audit"'
audit
audit
check "is used, whatever its case" '[ "$status" = 0 ] && [ "$focus" = code-smells ] && [ "$(description From:Audit)" = "Opened by auditor. Last focus: code-smells" ]'

echo "== audit: without the label"
new_world auditor
audit
check "the audit stops and says what to run" '[ "$status" != 0 ] && [ -z "$focus" ] && grep -qF "role=labels" <<<"$output"'
configure '.labels.source_auditor = ""'
audit
check "also when the project gives it no name" '[ "$status" != 0 ] && grep -qF "labels.source_auditor" <<<"$output"'

echo "== audit: what the auditor is told"
prompt="$(cd "$project" && ROLE=auditor FOCUS=architecture bash "$KIT/scripts/build-prompt.sh")"
check "the prompt names the focus" 'grep -qF "The focus of this audit is **architecture**" <<<"$prompt"'
check "the role describes every focus of the rotation" '[ "$(grep -cE "^- \*\*\`(bugs|code-smells|architecture)\`\*\*" <<<"$prompt")" = 3 ]'
check "the report names the focus" 'grep -qF "Focus: <" <<<"$prompt"'
check "only the auditor gets a focus" '! (cd "$project" && ROLE=triager bash "$KIT/scripts/build-prompt.sh") | grep -qF "The focus of this audit"'

echo "== audit: findings that were reported before"
new_world auditor
given_github <<'YAML'
issues:
  - { number: 1, title: Old finding, state: closed, labels: ["source:auditor"], body: "Text\n<!-- routine:auditor item:finding:old-guzzle rev:abc -->" }
  - { number: 2, title: No marker, labels: ["source:auditor"] }
  - { number: 3, title: Not from an audit }
YAML
prompt="$(cd "$project" && ROLE=auditor bash "$KIT/scripts/build-prompt.sh")"
listing="$(sed -nE 's/^ *(gh issue list --state all .*)$/\1/p' <<<"$prompt" | head -n 1)"
check "the command in the role lists them all, also closed ones, with their slug" '[ "$(bash -c "$listing")" = "$(printf "2\tOPEN\tNo marker\t\n1\tCLOSED\tOld finding\tfinding:old-guzzle")" ]'

check "a proposal the owner accepted is recognised by the triager" '
  grep -qF "To accept this proposal" <<<"$prompt" && (cd "$project" && ROLE=triager bash "$KIT/scripts/build-prompt.sh") | grep -qF "\"To accept this proposal\""'

echo "== audit: its session"
action="$KIT/.github/actions/run-role/action.yml"
step() { NAME="$1" yq -r '.runs.steps | to_entries[] | select(.value.id == strenv(NAME)) | .key' "$action"; }
check "the focus is chosen after the install and before the prompt" '
  setup="$(yq -r ".runs.steps | to_entries[] | select(.value.uses // \"\" | contains(\"setup-project\")) | .key" "$action")"
  [ "$setup" -lt "$(step focus)" ] && [ "$(step focus)" -lt "$(step build)" ]'
check "only for the auditor, and it reaches the prompt" '[ "$(yq -r ".runs.steps[] | select(.id == \"focus\") | .if" "$action")" = "inputs.role == '"'auditor'"'" ] &&
  [ "$(yq -r ".runs.steps[] | select(.id == \"build\") | .env.FOCUS" "$action")" = "\${{ steps.focus.outputs.focus }}" ]'
