#!/usr/bin/env bash
# Runs the project's test commands (commands.test and commands.test_js) on the checked out base branch. A
# command that fails runs once more: only two failures in a row count.
# Writes the step output state:
#   green    every command passed, at the first or the second try
#   broken   a command failed twice. $RUNNER_TEMP/base-branch has N.command and N.output for each of them
#   unknown  nothing failed twice, but there was no time to finish
# Runs code of the project, so its step gets no token. Needs KIT and DEADLINE.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

minutes="$(base_minutes)"
end=$((SECONDS + ${BASE_SECONDS:-$((minutes * 60))}))   # the self-test sets BASE_SECONDS
rm -rf "$base_failures"
mkdir -p "$base_failures"

# try COMMAND OUTPUT: passed, failed or unfinished.
try() {
  local left=$((end - SECONDS)) code=0
  if [ "$left" -le 0 ]; then echo unfinished; return; fi
  timeout --kill-after=10 "$left" bash -euo pipefail -c "$1" > "$2" 2>&1 < /dev/null || code=$?
  # A command can end with the exit code of timeout by itself, so the clock decides.
  if [ "$code" = 0 ]; then echo passed; elif [ "$SECONDS" -ge "$end" ]; then echo unfinished; else echo failed; fi
}

state=green
report=""
n=0
for key in test test_js; do
  command="$(config_get "commands.$key")"
  [ -n "$command" ] || continue
  n=$((n + 1))
  result="$(try "$command" "$base_failures/$n.output")"
  if [ "$result" = failed ]; then
    result="$(try "$command" "$base_failures/$n.output")"
    if [ "$result" = passed ]; then result="failed once, then passed"; elif [ "$result" = failed ]; then result="failed twice"; fi
  fi
  report+="- \`$command\`: $result"$'\n'
  case "$result" in
    "failed twice") state=broken; printf '%s\n' "$command" > "$base_failures/$n.command" ;;
    unfinished) if [ "$state" = green ]; then state=unknown; fi ;;
  esac
done

if [ "$state" = unknown ]; then echo "::notice::The tests of the base branch did not end in $minutes minutes. The run goes on without a result."; fi
print_report "Base branch" "$report"
out state "$state"
