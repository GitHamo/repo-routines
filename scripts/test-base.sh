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
end=$((SECONDS + minutes * 60))
found="${RUNNER_TEMP:-/tmp}/base-branch"
rm -rf "$found"
mkdir -p "$found"

# try COMMAND OUTPUT: passed, failed or unfinished.
try() {
  local left=$((end - SECONDS)) code=0
  if [ "$left" -le 0 ]; then echo unfinished; return; fi
  timeout --kill-after=10 "$left" bash -euo pipefail -c "$1" > "$2" 2>&1 < /dev/null || code=$?
  case "$code" in 0) echo passed ;; 124 | 137) echo unfinished ;; *) echo failed ;; esac
}

state=green
report=""
n=0
for key in test test_js; do
  command="$(config_get "commands.$key")"
  [ -n "$command" ] || continue
  n=$((n + 1))
  result="$(try "$command" "$found/$n.output")"
  if [ "$result" = failed ]; then
    result="$(try "$command" "$found/$n.output")"
    if [ "$result" = passed ]; then result="failed once, then passed"; elif [ "$result" = failed ]; then result="failed twice"; fi
  fi
  report+="- \`$command\`: $result"$'\n'
  case "$result" in
    "failed twice") state=broken; printf '%s\n' "$command" > "$found/$n.command" ;;
    unfinished) if [ "$state" = green ]; then state=unknown; fi ;;
  esac
done

if [ "$state" = unknown ]; then echo "::notice::The tests of the base branch did not end in $minutes minutes. The run goes on without a result."; fi
print_report "Base branch" "$report"
out state "$state"
