#!/usr/bin/env bash
# Builds the config, prompt and Claude args for every role against tests/fixtures
# and checks the results, then runs the kit's scripts against a fake GitHub and a local git
# remote (tests/world.sh). Runs locally and in the kit's CI, without network access.
# Usage: selftest.sh [part...]   Parts: a role name, config-names, policies, start,
#        fake-github, labels, time, claim, delivery, vet-prs, ci, rounds, further-rounds,
#        ready-to-merge, blocked, pick, queue, base, resume, pick-pr, revise, resolve, audit, triage, outsiders, session, template, install. Default: all.
# Needs git, jq and mikefarah yq v4.
# shellcheck disable=SC2001,SC2016,SC2031,SC2034,SC2329  # checks are eval'd strings that use variables set in the loop
set -euo pipefail
KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export KIT
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp -R "$KIT/tests/fixtures/." "$work/"
cd "$work"
export RUNNER_TEMP="$work" GITHUB_REPOSITORY="example/project"

parts=" $* "
for part in "$@"; do
  [ -f "$KIT/policies/$part.yml" ] || [[ " config-names policies start fake-github labels time claim delivery vet-prs ci rounds further-rounds ready-to-merge blocked pick queue base resume pick-pr revise resolve audit triage outsiders session template install " == *" $part "* ]] || { echo "Unknown part: $part" >&2; exit 2; }
done
wanted() { [ "$parts" = "  " ] || [[ "$parts" == *" $1 "* ]]; }

fail=0
output=""   # of the last kit script, set by run_kit
check() {
  # Without pipefail: in "... | grep -q X" grep stops at the first match, and what still writes to it then fails.
  set +o pipefail
  if eval "$2"; then set -o pipefail; echo "  ok    $1"; return; fi
  set -o pipefail
  echo "  FAIL  $1"
  [ -z "$output" ] || sed 's/^/        | /' <<<"$output"
  fail=1
}

for policy in "$KIT"/policies/*.yml; do
  ROLE="$(basename "$policy" .yml)"
  wanted "$ROLE" || continue
  export ROLE
  echo "== $ROLE"
  unset ROUTINES_CONFIG
  : > "$work/out" ; : > "$work/env"
  GITHUB_OUTPUT="$work/out" GITHUB_ENV="$work/env" bash "$KIT/scripts/read-config.sh" > /dev/null
  ROUTINES_CONFIG="$(sed -n 's/^ROUTINES_CONFIG=//p' "$work/env")"
  export ROUTINES_CONFIG
  check "php output" 'grep -qx "php=8.3" "$work/out"'
  check "extensions joined" 'grep -qx "php_extensions=bcmath, pdo_sqlite" "$work/out"'

  prompt="$(bash "$KIT/scripts/build-prompt.sh")"
  args="$(ARGS_FILE="$work/argv" bash "$KIT/scripts/build-args.sh" 2>"$work/notices")"
  mapfile -d '' -t argv < "$work/argv"

  check "prompt names role and repo" 'grep -q "^# Session: $ROLE for example/project" <<<"$prompt"'
  check "without a number the role picks its own work" '! grep -q "given item: " <<<"$prompt"'
  check "prompt names the given number" 'grep -qF "given item: **#12**" <<<"$(NUMBER=12 bash "$KIT/scripts/build-prompt.sh")"'
  with_prs="$(PULL_REQUESTS="12@0123456789abcdef0123 15@fedcba98765432100123" bash "$KIT/scripts/build-prompt.sh")"
  check "prompt lists the chosen pull requests" 'grep -qF -- "- #12 at commit 0123456789abcdef0123" <<<"$with_prs" && grep -qF -- "- #15 at commit fedcba98765432100123" <<<"$with_prs"'
  check "with the marker to copy for each of them" 'grep -qF "<!-- routine:$ROLE item:pr#12 rev:0123456789ab -->" <<<"$with_prs" && grep -qF "<!-- routine:$ROLE item:pr#15 rev:fedcba987654 -->" <<<"$with_prs"'
  check "prompt includes role file" 'grep -qF "$(head -1 "$KIT/roles/$ROLE.md")" <<<"$prompt"'
  check "prompt includes contracts" 'grep -q "## Contract: labels" <<<"$prompt"'
  check "prompt includes project doc" 'grep -q "Controllers stay thin" <<<"$prompt"'
  check "missing doc skipped" '! grep -q "docs/missing.md" <<<"$(grep "^## Project doc" <<<"$prompt")"'
  check "every role skips issues a human does" 'grep -qF "Every role skips an issue with \`ready-for-human\`" <<<"$prompt"'
  check "a question for the owner is another label" 'grep -qF "| \`needs-decision\` |" <<<"$prompt"'
  check "markers under all earlier role names count" '[ "$(grep -cxE "\| \`(reviewer-scan\` \| \`auditor|tester-issues\` \| \`triager|tester-prs\` \| \`tester|reviewer-prs\` \| \`reviewer|fixer\` \| \`implementer)\` \|" <<<"$prompt")" = 5 ]'
  check "label mapped in prompt" 'grep -q "ready-for-agent" <<<"$prompt"'
  check "no raw placeholders in prompt" '! grep -qE "\{\{[a-z_.]+\}\}" <<<"$prompt"'
  check "no raw placeholders in args" '! grep -qE "\{\{" <<<"$args"'
  check "args have model and turns" 'grep -qE "^--model \"[a-z]+\" --max-turns [0-9]+" <<<"$args"'
  want_model="$(ROLE="$ROLE" yq -r '.models[strenv(ROLE)]' "$KIT/defaults.yml")"
  [ "$ROLE" = planner ] && want_model=sonnet
  check "model from table (or project override)" 'grep -qF -- "--model \"$want_model\"" <<<"$args"'
  check "argv file starts with model" '[ "${argv[0]}" = --model ] && [ "${argv[2]}" = --max-turns ]'
  check "argv file matches text args" '[ "$(printf "\"%s\" " "${argv[@]:5}" | grep -o "\"Bash" | wc -l)" = "$(grep -o "\"Bash" <<<"$args" | wc -l)" ]'

  case "$ROLE" in
    auditor|triager|tester)
      check "tester may use the toolchain" '[ "$(grep -oE "\"Bash\((npm|npx|node|php|composer) \*\)\"" <<<"${args%%--disallowedTools*}" | sort -u | wc -l)" = 5 ] && ! grep -qE "\"Bash\((npm|npx|node|php|composer) \*\)\"" <<<"${args#*--disallowedTools}"'
      check "tester cannot commit or push" 'denied="${args#*--disallowedTools}"; grep -qF "Bash(git commit *)" <<<"$denied" && grep -qF "Bash(git push *)" <<<"$denied"' ;;
    *) check "no open toolchain" '! grep -qE "\"Bash\((npm|npx|node|php) \*\)" <<<"$args"' ;;
  esac
  case "$ROLE" in
    auditor|triager|tester|implementer) check "build command filled" 'grep -qF "Bash(npm run build *)" <<<"$args"' ;;
  esac

  if [[ " $(yq -r '.routines.vet-prs.roles | join(" ")' "$KIT/contracts/routines.yml") " == *" $ROLE "* ]]; then
    check "vet-prs never changes code: its roles cannot write contents, commit or push" '[ "$(yq -r .github.contents "$policy")" = read ] && denied="${args#*--disallowedTools}" && grep -qF "Bash(git commit *)" <<<"$denied" && grep -qF "Bash(git push *)" <<<"$denied"'
    check "it judges before it reads comments" 'grep -qF "Judge before you read what others said" <<<"$prompt" && grep -qF "do not look for markers on them" <<<"$prompt"'
  fi

  if [[ " $(yq -r '.routines.resolve-issue.roles | join(" ")' "$KIT/contracts/routines.yml") " == *" $ROLE "* ]]; then
    denied="${args#*--disallowedTools}"
    for never in "git push" "gh pr merge" "gh pr close" "gh issue close" "gh api"; do
      check "resolve-issue never runs: $never" 'grep -qF "\"Bash($never *)\"" <<<"$denied"'
    done
    check "resolve-issue never approves" 'grep -qE "\"Bash\(gh pr review \*( --approve \*)?\)\"" <<<"$denied"'
  fi

  if [ "$ROLE" = auditor ]; then
    denied="${args#*--disallowedTools}"
    for never in Edit NotebookEdit AskUserQuestion "Bash(git commit *)" "Bash(git push *)" "Bash(gh issue edit *)" "Bash(gh issue close *)"; do
      check "auditor never uses: $never" 'grep -qF "\"$never\"" <<<"$denied"'
    done
    for skill in diagnosing-bugs codebase-design improve-codebase-architecture code-review; do
      check "auditor may use the skill $skill" 'grep -qF "\"Skill($skill)\"" <<<"${args%%--disallowedTools*}"'
    done
    check "auditor runs on Opus" '[ "${argv[1]}" = opus ]'
    check "at most ten new issues per audit" '[ "$(yq -r .limits.max_new_issues "$policy")" = 10 ] && [ "$(yq -r .limits.auditor_new_issues "$KIT/defaults.yml")" = 10 ]'
  fi

  case "$ROLE" in
    triager|planner|implementer) check "human steps defined and used" 'grep -qx "### Human steps" <<<"$prompt" && grep -qi "human step.*as the labels contract defines it" <<<"$prompt"' ;;
  esac
  if [ "$ROLE" = implementer ]; then
    check "implementer override included" 'grep -q "Fixture override" <<<"$prompt"'
    check "argv keeps tool patterns whole" 'printf "%s\n" "${argv[@]}" | grep -qx "Bash(git push \*)"'
    check "implementer cannot push or open PRs" '! grep -qF "\"Bash(git push origin claude" <<<"$args" && grep -qF -- "--disallowedTools" <<<"$args"'
    check "implementer test command filled" 'grep -qF "Bash(./vendor/bin/phpunit -c phpunit.xml *)" <<<"$args"'
    check "implementer cannot change labels or comment: scripts do" '! grep -qE "\"Bash\(gh (issue|pr) (edit|comment) " <<<"${args%%--disallowedTools*}"'
    check "unset static command dropped" '! grep -q "(not configured)" <<<"$args" && grep -q "commands.static" "$work/notices"'
  else
    check "no other role's override" '! grep -q "Fixture override" <<<"$prompt"'
  fi
done

if wanted config-names; then
echo "== role names in a project's config"
export ROLE=tester
unset ROUTINES_CONFIG
run_config() { GITHUB_OUTPUT="$work/out" GITHUB_ENV="$work/env" PROJECT_CONFIG="$1" bash "$KIT/scripts/read-config.sh" 2>&1; }
renames=("reviewer-scan -> auditor" "tester-issues -> triager" "tester-prs -> tester" "reviewer-prs -> reviewer" "fixer -> implementer")
old_names="${renames[*]%% *}"
message_lists_renames() {
  local rename
  for rename in "${renames[@]}"; do grep -qF " $rename;" "$work/msg" || return 1; done
}
yq '.roles_enabled = ["triager"]' .routines/config.yml > "$work/old-enabled.yml"
check "the old setting roles_enabled stops the run" '! run_config "$work/old-enabled.yml" > "$work/msg" && grep -qF "roles_enabled -> routines_enabled" "$work/msg"'
NAMES="$old_names" yq '.models = (strenv(NAMES) | split(" ") | map({"key": ., "value": "opus"}) | from_entries)' .routines/config.yml > "$work/old-model.yml"
check "old names in models stop the run" '! run_config "$work/old-model.yml" > "$work/msg" && message_lists_renames'
for name in $old_names; do : > ".routines/overrides/$name.md"; done
check "old override files stop the run" '! run_config .routines/config.yml > "$work/msg" && message_lists_renames'
for name in $old_names; do rm ".routines/overrides/$name.md"; done
yq '.labels += {"verified": "a", "todo": "b", "human": "c"} | .limits.todo_wip = 3' .routines/config.yml > "$work/old-labels.yml"
check "old label and limit settings stop the run" '! run_config "$work/old-labels.yml" > "$work/msg" && grep -qF "labels.verified -> labels.ready;" "$work/msg" && grep -qF "labels.todo -> GitHub'"'"'s own issue status Todo" "$work/msg" && grep -qF "labels.human -> labels.needs_decision" "$work/msg" && grep -qF "limits.todo_wip -> " "$work/msg"'
yq '.labels.shortlist = "first"' .routines/config.yml > "$work/old-shortlist.yml"
check "a config with the old shortlist still runs, with a warning" 'run_config "$work/old-shortlist.yml" > "$work/msg" && grep -qF "::warning::labels.shortlist has no effect any more" "$work/msg"'
check "a config without it gives no warning" 'run_config .routines/config.yml > "$work/msg" && ! grep -qF shortlist "$work/msg"'
fi

# shellcheck source-path=SCRIPTDIR source=../tests/world.sh
source "$KIT/tests/world.sh"
# shellcheck source-path=SCRIPTDIR source=../tests/policies.sh
if wanted policies; then source "$KIT/tests/policies.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/start.sh
if wanted start; then source "$KIT/tests/start.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/fake-github.sh
if wanted fake-github; then source "$KIT/tests/fake-github.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/labels.sh
if wanted labels; then source "$KIT/tests/labels.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/time.sh
if wanted time; then source "$KIT/tests/time.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/claim.sh
if wanted claim; then source "$KIT/tests/claim.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/deliver.sh
if wanted delivery; then source "$KIT/tests/deliver.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/vet-prs.sh
if wanted vet-prs; then source "$KIT/tests/vet-prs.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/ci.sh
if wanted ci; then source "$KIT/tests/ci.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/rounds.sh
if wanted rounds; then source "$KIT/tests/rounds.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/further-rounds.sh
if wanted further-rounds; then source "$KIT/tests/further-rounds.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/ready-to-merge.sh
if wanted ready-to-merge; then source "$KIT/tests/ready-to-merge.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/blocked.sh
if wanted blocked; then source "$KIT/tests/blocked.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/pick.sh
if wanted pick; then source "$KIT/tests/pick.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/queue.sh
if wanted queue; then source "$KIT/tests/queue.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/base.sh
if wanted base; then source "$KIT/tests/base.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/resume.sh
if wanted resume; then source "$KIT/tests/resume.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/pick-pr.sh
if wanted pick-pr; then source "$KIT/tests/pick-pr.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/revise.sh
if wanted revise; then source "$KIT/tests/revise.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/resolve.sh
if wanted resolve; then source "$KIT/tests/resolve.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/audit.sh
if wanted audit; then source "$KIT/tests/audit.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/triage.sh
if wanted triage; then source "$KIT/tests/triage.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/outsiders.sh
if wanted outsiders; then source "$KIT/tests/outsiders.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/session.sh
if wanted session; then source "$KIT/tests/session.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/template.sh
if wanted template; then source "$KIT/tests/template.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/install.sh
if wanted install; then source "$KIT/tests/install.sh"; fi

echo
if [ "$fail" = 0 ]; then echo "selftest passed"; else echo "selftest FAILED"; fi
exit "$fail"
