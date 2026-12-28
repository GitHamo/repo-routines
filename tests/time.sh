#!/usr/bin/env bash
# Time limits: when a run must end, and how long each session and wait may then take. The clock is fixed.
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

window() { yq -i ".time_window = $1" "$project/.routines/config.yml"; }
at() { echo "$((clock + ($1 - 10) * 3600 + ${2:-0} * 60))"; }   # HOUR [MINUTE] of the fixed day, in UTC
# starts NOW: a run starts at that moment. ends_after MINUTES: how long it may take.
starts() {
  now="$1"
  : > "$world/out"
  REQUESTED=resolve-issue NUMBER="" ROUTINES_NOW="$now" GITHUB_OUTPUT="$world/out" run_kit start-run.sh
}
ends_after() { [ "$status" = 0 ] && [ "$(result deadline)" = "$((now + $1 * 60))" ]; }

echo "== time: when a run must end"
new_world implementer
starts "$(at 2)"
check "without a time window a run may take 150 minutes" 'ends_after 150'
window '{"start": "01:00", "end": "05:00"}'
starts "$(at 1)"
check "a run that starts with the window ends with it" 'ends_after 240'
starts "$(at 4 50)"
check "a late start shortens the run" 'ends_after 10'
starts "$(at 5)"
check "at its end the window is over: 150 minutes" 'ends_after 150'
starts "$(at 0 59)"
check "a run started before the window may also take 150 minutes" 'ends_after 150'
window '{"start": "22:30", "end": "02:00"}'
starts "$(at 23)"
check "a window over midnight, before midnight" 'ends_after 180'
starts "$(at 1 30)"
check "and after midnight" 'ends_after 30'
starts "$(at 12)"
check "but not at noon" 'ends_after 150'
if yq -n '0 | from_unix | tz("Europe/Berlin")' > /dev/null 2>&1; then
  window '{"start": "03:00", "end": "05:00", "timezone": "Europe/Berlin"}'
  starts "$(at 2)"
  check "the window is in the project's time zone" 'ends_after 60'
  window '{"start": "00:00", "end": "06:00", "timezone": "Europe/Berlin"}'
  starts 1774738800   # 2026-03-29 00:00 there; 02:00 becomes 03:00
  check "a window with a change to summer time still ends at its end" 'ends_after 300'
  starts 1792879200   # 2026-10-25 00:00 there; 03:00 becomes 02:00
  check "and with the change back" 'ends_after 420'
else
  echo "  skip  time zones: this machine does not know them (on Windows set ZONEINFO)"
fi
refused() { [ "$status" != 0 ] && [ -z "$(result routine)" ] && grep "::error::" <<<"$output" | grep -qF -- "$1"; }
for wrong in '{"start": "01:00"}' '{"end": "01:00"}' '{"start": "1:00", "end": "05:00"}' '{"start": "01:00", "end": "24:00"}' '{"start": "01:00", "end": "01:00"}'; do
  window "$wrong"
  starts "$(at 2)"
  check "$wrong stops the run" 'refused time_window'
done
window '{"start": "01:00", "end": "05:00", "timezone": "Nowhere/City"}'
starts "$(at 2)"
check "an unknown time zone stops the run" 'refused Nowhere/City'

echo "== time: how long a session may take"
# session LEFT [LIMIT]: the run has LEFT minutes left when the session is about to start.
session() { : > "$world/out"; DEADLINE="$((clock + $1 * 60))" LIMIT="${2:-}" GITHUB_OUTPUT="$world/out" run_kit session-time.sh; }
gets() { [ "$status" = 0 ] && [ "$(result minutes)" = "$1" ]; }
session 150
check "at most 55 minutes" 'gets 55'
session 150 45
check "or its own lower limit" 'gets 45'
session 30 45
check "never more than the run has left, less five minutes to hand over and decide" 'gets 25'
session 5
check "nothing is left: no session" 'gets 0 && grep -qF "::notice::" <<<"$output"'
session -20
check "also after the end" 'gets 0'
STARTS_ROUND=true session 25 45
check "a session that starts a round starts with 25 minutes left" 'gets 20'
STARTS_ROUND=true session 24 45
check "but not with 24, however long its job waited for a machine" 'gets 0'
DEADLINE="" run_kit session-time.sh
check "without an end the step fails instead of running without a limit" '[ "$status" != 0 ]'

echo "== time: a run that starts too late for a round"
given_github <<'YAML'
issues: [{ number: 5, title: Totals are wrong, labels: [ready-for-agent, "size:S"] }]
YAML
pick() { : > "$world/out"; NUMBER="${2:-}" DEADLINE="$((clock + $1 * 60))" GITHUB_OUTPUT="$world/out" run_kit pick-issue.sh; }
pick 25
check "25 minutes are enough to take an issue" '[ "$status" = 0 ] && [ "$(result issue)" = 5 ]'
for given in "" 5; do
  pick 24 "$given"
  check "24 are not: no issue ${given:+(a given one) }is taken, and the run says why" '[ "$status" = 0 ] && [ -z "$(result issue)" ] && grep "::notice::" <<<"$output" | grep -qF "24 minutes"'
done
