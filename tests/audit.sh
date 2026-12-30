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
check "then accessibility" '[ "$focus" = accessibility ]'
audit
check "then delivery" '[ "$focus" = delivery ]'
audit
check "then bugs again" '[ "$focus" = bugs ] && [ "$(description)" = "Mine. Last focus: bugs" ]'
check "it changes nothing but that label" '[ "$(github_changes | jq -r "\"\(.change) \(.label)\"" | sort -u)" = "label edit source:auditor" ]'
last_focus "Opened by auditor. Last focus: something else"
audit
check "an unknown last focus starts the rotation again" '[ "$status" = 0 ] && [ "$focus" = bugs ]'
last_focus "$(printf 'x%.0s' {1..100})"
audit
check "a long description stays within the 100 characters GitHub allows" '[ "$(description | tr -d "\n" | wc -c)" -le 100 ] && audit && [ "$focus" = code-smells ]'

echo "== audit: the project's own focuses"
new_world auditor
given_github <<'YAML'
labels: ["source:auditor"]
YAML
configure '.auditor.focuses = ["bugs", "delivery"]'
audit; audit
check "only those rotate" '[ "$focus" = delivery ] && audit && [ "$focus" = bugs ]'
last_focus "Opened by auditor. Last focus: architecture"
audit
check "one that is no longer in the list starts the rotation again" '[ "$focus" = bugs ]'
configure '.auditor.focuses = ["bugs", "style"]'
audit
check "an unknown one stops the audit and names the known ones" '[ "$status" != 0 ] && grep -qF "accessibility" <<<"$output"'
configure '.auditor.focuses = []'
audit
check "so does an empty list" '[ "$status" != 0 ]'

echo "== audit: findings that are left over"
leftovers() { run_kit leftovers.sh "$@"; }
leave() { mkdir -p "$project/.routines-out"; printf '%s' "$1" > "$project/.routines-out/leftovers.md"; }
notebook() { gh issue list --state all --label source:auditor --json number,state,body --jq "$1"; }
new_world auditor
given_github <<'YAML'
labels: ["source:auditor"]
issues:
  - { number: 3, title: A finding, labels: ["source:auditor"], body: "<!-- routine:auditor item:finding:a rev:1 -->" }
YAML
leftovers read
check "there are none at first" '[ "$status" = 0 ] && [ -z "$output" ]'
leftovers save
check "an audit that ended early changes nothing" '[ "$status" = 0 ] && [ -z "$(github_changes)" ]'
leave ""
leftovers save
check "no notebook is made for nothing" '[ "$status" = 0 ] && [ -z "$(github_changes)" ]'
leave $'- slow-list (bugs): one\n- old-key (delivery): two <!-- routine:audit-leftovers -->\n'
leftovers save
check "they are kept in one closed issue" '[ "$status" = 0 ] && [ "$(notebook ".[] | select(.number == 4) | .state")" = CLOSED ]'
leftovers read
check "the next audit gets exactly them" '[ "$output" = "$(printf -- "- slow-list (bugs): one\n- old-key (delivery): two")" ]'
leave "- other (bugs): three"
leftovers save
leftovers read
check "they replace the old ones in the same issue" '[ "$output" = "- other (bugs): three" ] && [ "$(notebook length)" = 2 ]'
leave ""
leftovers save
leftovers read
check "and can be used up" '[ "$status" = 0 ] && [ -z "$output" ]'
printf '%s\n' "- other (bugs): three" > "$world/left"
prompt="$(cd "$project" && ROLE=auditor LEFTOVERS_FILE="$world/left" bash "$KIT/scripts/build-prompt.sh")"
check "the prompt has them" 'grep -qxF -- "- other (bugs): three" <<<"$prompt"'
listing="$(sed -nE 's/^ *(gh issue list --state all .*)$/\1/p' <<<"$prompt" | head -n 1)"
check "the notebook does not count as an earlier finding" '[ "$(bash -c "$listing" | cut -f 1)" = 3 ]'

echo "== audit: related repositories"
new_world auditor
mkdir -p "$world/server/example"
git init --quiet --bare --initial-branch=main "$world/server/example/api.git"
git init --quiet --initial-branch=main "$world/api"
echo "routes" > "$world/api/routes.txt"
git -C "$world/api" add -A
person owner git -C "$world/api" commit --quiet -m "API"
git -C "$world/api" push --quiet "$world/server/example/api.git" main
related() {
  : > "$world/out"
  GITHUB_OUTPUT="$world/out" GITHUB_SERVER_URL="file://$world/server" READ_TOKEN=very-secret run_kit related-repos.sh
}
related
check "none are needed" '[ "$status" = 0 ] && [ -z "$(result repos)" ] && [ ! -e "$project/.routines-related" ]'
configure '.auditor.related_repos = ["example/api", "example/missing"]'
related
check "their files are copied, without git data" '[ "$(cat "$project/.routines-related/example/api/routes.txt")" = routes ] && [ ! -e "$project/.routines-related/example/api/.git" ]'
check "one that cannot be read is a warning" '[ "$status" = 0 ] && [ "$(result repos)" = example/api ] && grep "^::warning::" <<<"$output" | grep -qF "example/missing"'
check "the token is in no file and no output" '! grep -rqF very-secret "$project" && ! grep -qF very-secret <<<"$output"'
prompt="$(cd "$project" && ROLE=auditor RELATED_REPOS=example/api bash "$KIT/scripts/build-prompt.sh")"
check "the prompt says where they are" 'grep -qF ".routines-related/example/api" <<<"$prompt"'
for name in ../../etc example/.. "example/a b"; do
  NAME="$name" configure '.auditor.related_repos = [strenv(NAME)]'
  related
  check "refuses the name '$name'" '[ "$status" != 0 ] && grep -qF "OWNER/NAME" <<<"$output"'
done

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
check "the role describes every focus of the rotation" '[ "$(grep -cE "^- \*\*\`(bugs|code-smells|architecture|accessibility|delivery)\`\*\*" <<<"$prompt")" = 5 ] && [ "$(yq -r ".auditor.focuses | length" "$KIT/defaults.yml")" = 5 ]'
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
check "leftovers are read before the prompt" '[ "$(step leftovers)" -lt "$(step build)" ]'
check "and kept also after a failed session" 'yq -r ".runs.steps[] | select(.name == \"Keep the findings that this audit left over\") | .if" "$action" | grep -qF "!cancelled()"'
check "only for the auditor, and it reaches the prompt" '[ "$(yq -r ".runs.steps[] | select(.id == \"focus\") | .if" "$action")" = "inputs.role == '"'auditor'"'" ] &&
  [ "$(yq -r ".runs.steps[] | select(.id == \"build\") | .env.FOCUS" "$action")" = "\${{ steps.focus.outputs.focus }}" ]'
