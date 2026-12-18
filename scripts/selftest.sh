#!/usr/bin/env bash
# Builds the config, prompt and Claude args for every role against tests/fixtures
# and checks the results. Runs locally and in the kit's CI. Needs mikefarah yq v4.
# shellcheck disable=SC2016,SC2034  # checks are eval'd strings that use variables set in the loop
set -euo pipefail
KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export KIT
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp -R "$KIT/tests/fixtures/." "$work/"
cd "$work"
export RUNNER_TEMP="$work" GITHUB_REPOSITORY="example/project"

fail=0
check() { if eval "$2"; then echo "  ok    $1"; else echo "  FAIL  $1"; fail=1; fi; }

for policy in "$KIT"/policies/*.yml; do
  ROLE="$(basename "$policy" .yml)"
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

  if [ "$ROLE" = fixer ]; then
    check "fixer override included" 'grep -q "Fixture override" <<<"$prompt"'
    check "argv keeps tool patterns whole" 'printf "%s\n" "${argv[@]}" | grep -qx "Bash(git push origin claude/\*)"'
    check "fixer push limited to prefix" 'grep -qF "\"Bash(git push origin claude/*)\"" <<<"$args"'
    check "fixer test command filled" 'grep -qF "Bash(./vendor/bin/phpunit -c phpunit.xml *)" <<<"$args"'
    check "fixer base branch push denied" 'grep -qF "\"Bash(git push origin develop*)\"" <<<"$args"'
    check "unset static command dropped" '! grep -q "(not configured)" <<<"$args" && grep -q "commands.static" "$work/notices"'
  else
    check "no other role's override" '! grep -q "Fixture override" <<<"$prompt"'
  fi
done

echo
if [ "$fail" = 0 ]; then echo "selftest passed"; else echo "selftest FAILED"; fi
exit "$fail"
