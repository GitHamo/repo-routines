#!/usr/bin/env bash
# After scripts/test-base.sh found the base branch broken: opens one ready bug with the output of the failed
# commands, or reuses the open one. Its marker (contracts/markers.md) recognises it.
# The bug may still be claimed for a pull request that was merged but did not help. Then the claim is released,
# with the new output in a comment, so that it can be picked again. One that a human closed was turned down, so
# the claim then stays.
# The output is cleaned of secrets and cut by scripts/clean-output.jq.
# Writes the step output bug: its number. Runs in the same job and checkout as test-base.sh. Needs KIT and a
# GH_TOKEN with issues: write and pull-requests: read.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

repo="$(config_get repo)"
export GH_REPO="$repo"
base="$(config_get base_branch)"
in_progress="$(config_get labels.in_progress)"
sha="$(git rev-parse HEAD)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Values that must not appear: of variables with a telling name, in the environment and the project's .env files.
secrets="$({ env; cat .env .env.* 2> /dev/null || true; } | jq -Rn '[inputs
  | capture("^\\s*(?:export\\s+)?(?<name>\\w+)=(?<value>.*?)\\s*$")
  | select(.name | test("password|passwd|_pass$|_pwd$|secret|token|key|credential|auth(?!or)|dsn"; "i"))
  | .value | gsub("^[\"\u0027]|[\"\u0027]$"; "") | select(length >= 8)] | unique | sort_by(-length)')"

text() {
  local file
  echo "The tests of \`$base\` failed twice in a row at commit $sha. Until this is fixed, \`resolve-issue\` takes no other issue."
  for file in "$base_failures"/*.command; do
    # shellcheck disable=SC2016  # Markdown, nothing to expand
    printf '\n`%s`\n\n```text\n' "$(cat "$file")"
    # Far more than what is kept, so that a secret is still whole when it is looked for.
    tail -c 200000 "${file%.command}.output" | jq -Rrs --argjson secrets "$secrets" -f "$KIT/scripts/clean-output.jq" | tr -d '\r'
    printf '```\n'
  done
  printf '\n<!-- routine:report-base item:finding:broken-base-branch rev:%s -->\n\n---\n' "${sha:0:12}"
  echo "_Automated by the $repo **report-base** script_"
}
text > "$work/text.md"

open_issues > "$work/issues.json"
bug="$(jq -r '[.[] | select(.user.login == "github-actions[bot]"
    and (.body // "" | test("(?:^|\n)\\s*<!-- *routine:report-base +item:finding:broken-base-branch +rev:\\S+ *-->")))
  | .number] | min // ""' "$work/issues.json" | tr -d '\r')"

if [ -z "$bug" ]; then
  labels=()
  for key in ready type_bug; do
    label="$(config_get "labels.$key")"
    if [ -n "$label" ]; then labels+=(--label "$label"); fi
  done
  url="$(gh issue create --title "The tests of $base fail" "${labels[@]}" --body-file "$work/text.md")"
  bug="${url##*/}"
  outcome="opened #$bug"
else
  outcome="#$bug is open for it already"
  claim="$(claimed_at "$bug")"
  if [ -n "$claim" ]; then
    list_prs all > "$work/prs.json"
    # The newest pull request since the claim, or an open one.
    state="$(prs_of_issues "$work/prs.json" | jq -r --arg bug "$bug" --arg claim "$claim" '
      [.[$bug] // [] | .[] | select(.state == "OPEN" or .createdAt >= $claim) | .state]
      | if index("OPEN") then "OPEN" else last // "" end' | tr -d '\r')"
    if [ "$state" = MERGED ]; then
      gh issue comment "$bug" --body-file "$work/text.md" > /dev/null
      gh issue edit "$bug" --remove-label "$in_progress" > /dev/null
      outcome+=", and can be picked again"
    fi
  fi
fi

out bug "$bug"
echo "::notice::The base branch is broken: $outcome. This run works on nothing else."
print_report "Broken base branch" "The tests of $base fail: $outcome."$'\n'
