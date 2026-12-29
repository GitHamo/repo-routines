#!/usr/bin/env bash
# The rounds of resolve-issue: the scripts between the sessions, in the order and with the hand-overs of
# run-role.yml. The sessions themselves are played by the test. Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

workflow="$KIT/.github/workflows/run-role.yml"
bot='github-actions[bot]'
step() { : > "$world/out"; GITHUB_OUTPUT="$world/out" run_kit "$1"; }
# Runs the kit scripts of the job that picks, as the workflow lists them.
pick_job() {
  local script
  for script in $(yq -r '.jobs.pick.steps[].run // ""' "$workflow" | grep -oE '[a-z-]+\.sh'); do step "$script"; done
}
labels_of() { gh "$1" view "$2" --json labels --jq '[.labels[].name] | join(" ")'; }
# judges ROLE LABEL: what a judging session leaves on the pull request it was given.
judges() {
  : > "$world/out"
  ROLE="$1" NUMBER="$pr" GITHUB_OUTPUT="$world/out" run_kit prs-to-vet.sh
  local given; given="$(result prs)"
  [ "${given%@*}" = "$pr" ] || return 1
  gh pr edit "$pr" --add-label "$2" > /dev/null
  gh pr comment "$pr" --body "<!-- routine:$1 item:pr#$pr rev:${given#*@} -->" > /dev/null
}
# Everything up to the verdicts: planner, pick, claim, implementer, delivery.
round() {
  new_world implementer
  given_github <<YAML
labels: [in-progress, blocked, needs-decision, "test:passed", "test:failed", "review:ok", "review:changes", ready-to-merge]
issues:
  - { number: 2, title: Totals are wrong, labels: [ready-for-agent, "size:S"] }
  - number: 3
    title: Best on paper
    labels: [ready-for-agent, "size:S", "type:bug"]
    comments: [{ author: "$bot", body: "Blocked by #4: it needs the new column." }]
  - { number: 4, title: New column, labels: [ready-for-agent] }
YAML
  pick_job
  issue="$(result issue)"
  NUMBER="$issue" step claim-issue.sh
  branch="$(result branch)"
  claimed="$(labels_of issue "$issue")"
  commit_on "$branch" "Fix totals"
  BRANCH="$branch" step pack-work.sh
  NUMBER="$issue" BRANCH="$branch" step deliver.sh
  pr="$(result pr)"
}

echo "== resolve-issue: a round that ends finished"
round
check "a blocker the planner just found counts for the pick" '[ "$issue" = 2 ]'
check "the picked issue is claimed" '[[ " $claimed " == *" in-progress "* ]]'
check "it gets one pull request" '[ -n "$pr" ] && [ "$(gh pr list --state all --json number,isDraft --jq "map(\"\(.number) \(.isDraft)\") | join(\",\")")" = "$pr false" ]'
check "the tester and the reviewer both get it" 'judges tester "test:passed" && judges reviewer "review:ok"'
NUMBER="$pr" step wait-for-ci.sh
MERGEABLE_WAIT=0 step ready-to-merge.sh
check "it ends finished" '[ "$status" = 0 ] && [[ " $(labels_of pr "$pr") " == *" ready-to-merge "* ]]'
NUMBER="$pr" step next-step.sh
check "the remaining rounds are skipped" '[ "$(result step)" = stop ]'
check "the base branch did not change, nothing is merged or closed" '[ "$(pushed_branches)" = "created $branch" ] && [ "$(gh pr list --json number --jq length) $(gh issue list --json number --jq length)" = "1 3" ]'

echo "== resolve-issue: rejected, then finished in the next round"
round
check "the reviewer also judges what the tester rejected" 'judges tester "test:failed" && judges reviewer "review:ok"'
first="$pr"
NUMBER="$pr" step wait-for-ci.sh
NUMBER="$pr" step next-step.sh
check "a further round follows" '[ "$(result step)" = round ]'
git -C "$project" fetch --quiet origin
PR="$pr" step continue-branch.sh
tip="$(result tip)"
NUMBER="$pr" run_kit findings.sh
check "with the findings" '[ "$status" = 0 ] && grep -qF "### From tester" <<<"$output" && grep -qF "### From next-step" <<<"$output"'
commit_on "$branch" "Fix the rest"
BRANCH="$branch" step pack-work.sh
NUMBER="$issue" PR="$pr" TIP="$tip" BRANCH="$branch" step deliver.sh
pr="$(result pr)"
check "the same pull request gets the new commits" '[ "$pr" = "$first" ] && [ "$(gh pr list --state all --json number --jq length)" = 1 ]'
gh pr edit "$pr" --remove-label "test:failed" > /dev/null
check "both judge it again" 'judges tester "test:passed" && judges reviewer "review:ok"'
NUMBER="$pr" step wait-for-ci.sh
NUMBER="$pr" step next-step.sh
check "the remaining round is skipped" '[ "$(result step)" = stop ]'
MERGEABLE_WAIT=0 step ready-to-merge.sh
check "it ends finished" '[ "$status" = 0 ] && [[ " $(labels_of pr "$pr") " == *" ready-to-merge "* ]]'

echo "== resolve-issue: the workflow"
jobs() { yq -o=json -I0 ".jobs.$1" "$workflow" | jq -r "$2"; }
check "no session can push: not with its own token, and it never gets the other one" '[ "$(yq -o=json -I0 ".jobs" "$workflow" | jq -r "[to_entries[] | select(.key | test(\"^(planner|implementer|tester|reviewer)(-[23])?$\")) | select(.value.permissions.contents == \"read\" and (.value | tostring | contains(\"ROUTINES_GH_TOKEN\") | not))] | length")" = 10 ]'
check "delivery runs on another machine than the session" '[ "$(jobs deliver ".[\"runs-on\"]")" = ubuntu-latest ]'
check "the work is handed over also when the session failed or ran out of time" '[ "$(jobs implementer "(.steps[-3].uses | endswith(\"/run-role\")) and (.steps[-4].env.LIMIT < 55) and (.steps[-2:] | all(.if | contains(\"always()\")))")" = true ]'
check "and delivered or released whatever happened to that job" '[ "$(jobs deliver "(.if | contains(\"always()\")) and .steps[-1].if == \"always()\"")" = true ]'
for job in tester reviewer ci; do
  check "$job follows a pull request, also after a failed session" 'jobs "$job" .if | grep -qF "!cancelled()" && jobs "$job" .if | grep -qF "needs.deliver.outputs.pr != "'
done
check "the decision waits for both verdicts and CI" '[ "$(jobs ready-to-merge "(.needs | contains([\"tester\", \"reviewer\", \"ci\"])) and true")" = true ]'
# Rounds 2 and 3 are copies of round 1. What differs on purpose is taken out: needs and conditions, how the
# branch is prepared, and which pull request and artifact it is. scripts/check-policies.sh checks the order.
copies="$(yq -o=json -I0 .jobs "$workflow" | jq -r 'def bare: del(.needs, .if)
    | .steps |= map(select(.id != "branch") | del(.with.pull_request, .with.number, .env.PR, .env.LAST_ROUND))
    | tojson | gsub(" \\|\\| needs\\.resume\\.outputs\\.(pr|issue)"; "") | gsub("(?<job>implementer|deliver|implementer-work)-[23]"; .job) | gsub("(?<job>needs\\.[a-z]+)-[23]"; .job);
  . as $jobs | ("implementer", "deliver", "tester", "reviewer", "ci", "next") as $job | ("-2", "-3") as $n
  | "\($job)\($n) \(($jobs[$job] | bare) == ($jobs[$job + $n] | bare))"')"
check "rounds 2 and 3 do the same as round 1" '[ "$(grep -c " true$" <<<"$copies")" = 12 ] || { echo "$copies"; false; }'
for n in "" -2; do
  next="-$((${n:--1} * -1 + 1))"
  check "round ${next#-} starts only when the round before it was rejected" '[ "$(yq "[.jobs.implementer$next.if, .jobs.deliver$next.if] | map(contains(\"needs.next$n.outputs.step == '"'round'"'\")) | all" "$workflow")" = true ]'
done
check "every round checks its time again when its machine is there" '[ "$(yq -o=json -I0 .jobs "$workflow" | jq "[to_entries[] | select(any(.value.steps[]?; .env.STARTS_ROUND == \"true\")) | .key] | join(\" \")" -r)" = "implementer implementer-2 implementer-3" ]'
check "only the last round knows that none follows" '[ "$(yq "[.jobs[].steps[] | select(.env.LAST_ROUND)] | length" "$workflow")" = 1 ] && [ "$(jobs next-3 ".steps[-1].env.LAST_ROUND")" = true ]'
check "a further round knows its pull request" '[ "$(yq -o=json -I0 .jobs "$workflow" | jq "[.[\"implementer-2\", \"implementer-3\"].steps[] | select(.uses // \"\" | endswith(\"/run-role\")) | .with.pull_request == \"\${{ needs.deliver.outputs.pr || needs.resume.outputs.pr }}\"] == [true, true]")" = true ]'
check "the final decision waits for the last round" '[ "$(jobs ready-to-merge ".needs | index(\"next-3\") != null")" = true ]'
check "every script that needs the end of the run gets it" '[ "$(yq -o=json -I0 .jobs "$workflow" | jq "[.[].steps[] | select(.run // \"\" | test(\"(session-time|resume|pick-pr|pick-issue|wait-for-ci|next-step)\\\\.sh\")) | .env.DEADLINE == \"\${{ needs.start.outputs.deadline }}\"] | (length > 15) and all")" = true ]'
