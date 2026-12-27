#!/usr/bin/env bash
# Builds the config, prompt and Claude args for every role against tests/fixtures
# and checks the results, then runs the kit's scripts against a fake GitHub and a local git
# remote (tests/world.sh). Runs locally and in the kit's CI, without network access.
# Usage: selftest.sh [part...]   Parts: a role name, config-names, fake-github, delivery. Default: all.
# Needs git, jq and mikefarah yq v4.
# shellcheck disable=SC2001,SC2016,SC2031,SC2034  # checks are eval'd strings that use variables set in the loop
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
  [ -f "$KIT/policies/$part.yml" ] || [[ " config-names fake-github delivery " == *" $part "* ]] || { echo "Unknown part: $part" >&2; exit 2; }
done
wanted() { [ "$parts" = "  " ] || [[ "$parts" == *" $1 "* ]]; }

fail=0
output=""   # of the last kit script, set by run_kit
check() {
  if eval "$2"; then echo "  ok    $1"; return; fi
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
  enabled="$(sed -n 's/^enabled=//p' "$work/out")"

  if [ "$ROLE" = cleaner ]; then
    check "disabled role reports enabled=false" '[ "$enabled" = false ]'
  else
    check "enabled" '[ "$enabled" = true ]'
  fi
  check "php output" 'grep -qx "php=8.3" "$work/out"'
  check "extensions joined" 'grep -qx "php_extensions=bcmath, pdo_sqlite" "$work/out"'

  prompt="$(bash "$KIT/scripts/build-prompt.sh")"
  args="$(ARGS_FILE="$work/argv" bash "$KIT/scripts/build-args.sh" 2>"$work/notices")"
  mapfile -d '' -t argv < "$work/argv"

  check "prompt names role and repo" 'grep -q "^# Routine run: $ROLE for example/project" <<<"$prompt"'
  check "prompt includes role file" 'grep -qF "$(head -1 "$KIT/roles/$ROLE.md")" <<<"$prompt"'
  check "prompt includes contracts" 'grep -q "## Contract: labels" <<<"$prompt"'
  check "prompt includes project doc" 'grep -q "Controllers stay thin" <<<"$prompt"'
  check "missing doc skipped" '! grep -q "docs/missing.md" <<<"$(grep "^## Project doc" <<<"$prompt")"'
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
    triager|tester)
      check "tester may use the toolchain" '[ "$(grep -oE "\"Bash\((npm|npx|node|php|composer) \*\)\"" <<<"${args%%--disallowedTools*}" | sort -u | wc -l)" = 5 ] && ! grep -qE "\"Bash\((npm|npx|node|php|composer) \*\)\"" <<<"${args#*--disallowedTools}"'
      check "tester cannot commit or push" 'denied="${args#*--disallowedTools}"; grep -qF "Bash(git commit *)" <<<"$denied" && grep -qF "Bash(git push *)" <<<"$denied"' ;;
    *) check "no open toolchain" '! grep -qE "\"Bash\((npm|npx|node|php) \*\)" <<<"$args"' ;;
  esac
  case "$ROLE" in
    triager|tester|fixer) check "build command filled" 'grep -qF "Bash(npm run build *)" <<<"$args"' ;;
  esac

  if [ "$ROLE" = fixer ]; then
    check "fixer override included" 'grep -q "Fixture override" <<<"$prompt"'
    check "argv keeps tool patterns whole" 'printf "%s\n" "${argv[@]}" | grep -qx "Bash(git push \*)"'
    check "fixer cannot push or open PRs" '! grep -qF "\"Bash(git push origin claude" <<<"$args" && grep -qF -- "--disallowedTools" <<<"$args"'
    check "fixer test command filled" 'grep -qF "Bash(./vendor/bin/phpunit -c phpunit.xml *)" <<<"$args"'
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
yq '.roles_enabled = ["tester-extra"]' .routines/config.yml > "$work/partial.yml"
: > "$work/out"
run_config "$work/partial.yml" > /dev/null
check "a role is enabled only by its exact name" 'grep -qx "enabled=false" "$work/out"'
yq '.roles_enabled += ["tester-prs"]' .routines/config.yml > "$work/old-enabled.yml"
check "old name in roles_enabled stops the run" '! run_config "$work/old-enabled.yml" > "$work/msg" && grep -qF "tester-prs -> tester" "$work/msg"'
yq '.models["reviewer-prs"] = "opus"' .routines/config.yml > "$work/old-model.yml"
check "old name in models stops the run" '! run_config "$work/old-model.yml" > "$work/msg" && grep -qF "reviewer-prs -> reviewer" "$work/msg"'
: > .routines/overrides/tester-issues.md
check "old override file stops the run" '! run_config .routines/config.yml > "$work/msg" && grep -qF "tester-issues -> triager" "$work/msg"'
rm .routines/overrides/tester-issues.md
fi

# shellcheck source-path=SCRIPTDIR source=../tests/world.sh
source "$KIT/tests/world.sh"
# shellcheck source-path=SCRIPTDIR source=../tests/fake-github.sh
if wanted fake-github; then source "$KIT/tests/fake-github.sh"; fi
# shellcheck source-path=SCRIPTDIR source=../tests/deliver.sh
if wanted delivery; then source "$KIT/tests/deliver.sh"; fi

echo
if [ "$fail" = 0 ]; then echo "selftest passed"; else echo "selftest FAILED"; fi
exit "$fail"
