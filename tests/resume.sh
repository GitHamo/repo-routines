#!/usr/bin/env bash
# The start of a run after an earlier one crashed (scripts/resume.sh, scripts/release-crashed.sh).
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

bot='github-actions[bot]'
sha_a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
# resume [NUMBER] [MINUTES LEFT]
resume() {
  : > "$world/out"; : > "$FAKE_GITHUB/changes"
  NUMBER="${1:-}" DEADLINE="$((clock + ${2:-100} * 60))" GITHUB_OUTPUT="$world/out" run_kit resume.sh
}
resumes() { [ "$status" = 0 ] && [ "$(result pr) $(result issue) $(result step)" = "$1" ]; }
nothing="  "
# The only change is the comment that counts this resume.
only_counted() { [ "$(github_changes | jq -r .change)" = "pr comment" ] && github_changes | grep -qF "routine:resume-$1 item:pr#7 rev:${sha_a:0:12} "; }
silent() { [ -z "$(github_changes)" ]; }
says() { grep -qF -- "$1" <<<"$output"; }
labels_of() { gh issue view "$1" --json labels --jq '[.labels[].name] | join(" ")'; }

# unfinished FILTER: pull request 7 for the claimed issue 5, not judged yet; FILTER changes it. In a filter,
# judged(ROLE; LABEL) adds a verdict on the latest commit, and rejected(N) the markers of N earlier rounds.
unfinished() {
  yq -o=json . <<YAML | jq "def mark(\$role; \$rev; \$at): .pull_requests[0].comments += [{author: \"$bot\", created_at: \$at, body: \"<!-- routine:\(\$role) item:pr#7 rev:\(\$rev) -->\"}];
      def judged(\$role; \$verdict): mark(\$role; \"${sha_a:0:12}\"; \"2026-01-03T00:00:00Z\") | .pull_requests[0].labels += [\$verdict];
      def rejected(\$n): reduce range(\$n) as \$i (.; mark(\"next-step\"; \"00000000000\(\$i)\"; \"2026-01-02T0\(\$i):00:00Z\")); $1" | given_github
labels: [needs-decision, "test:passed", "test:failed", "review:ok", "review:changes"]
issues: [{ number: 5, labels: [ready-for-agent, "size:S", in-progress] }]
pull_requests: [{ number: 7, head: claude/issue-5, base: develop, sha: $sha_a }]
YAML
}

new_world implementer
echo "== resume: at the right step"
unfinished .
resume
check "no verdict on the latest commit: judge" 'resumes "7 5 judge" && only_counted judge'
unfinished 'mark("tester"; "000000000000"; "2026-01-02T00:00:00Z") | .pull_requests[0].labels = ["test:failed"]'
resume
check "also when an older commit was rejected" 'resumes "7 5 judge" && only_counted judge'
unfinished 'judged("tester"; "test:passed")'
resume
check "one verdict is missing and nothing rejected it: judge" 'resumes "7 5 judge" && only_counted judge'
unfinished 'judged("tester"; "test:failed") | judged("reviewer"; "review:ok")'
resume
check "rejected: implement; the round is counted when the crash came before that" 'resumes "7 5 implement" && [ "$(github_changes | grep -c "routine:next-step")" = 1 ] && github_changes | grep -qF "Round 1 of 3"'
resume
check "and not counted twice when the next run crashes too" 'resumes "7 5 implement" && only_counted implement'
unfinished 'judged("tester"; "test:failed")'
resume
check "rejected by the tester, the reviewer never came: implement" 'resumes "7 5 implement"'
unfinished 'judged("tester"; "test:passed") | judged("reviewer"; "review:ok") | .pull_requests[0].checks = [{name: "tests", conclusion: "failure"}]'
resume
check "passed by both, but CI failed: implement" 'resumes "7 5 implement"'

echo "== resume: rounds already used still count"
unfinished 'rejected(1) | judged("tester"; "test:failed") | judged("reviewer"; "review:ok")'
resume
check "the second rejection" 'resumes "7 5 implement" && github_changes | grep -qF "Round 2 of 3"'
unfinished 'rejected(2) | judged("tester"; "test:failed") | judged("reviewer"; "review:ok")'
resume
check "the third: the owner is asked instead" 'resumes "$nothing" && [ "$(gh pr view 7 --json labels --jq "[.labels[].name] | index(\"needs-decision\") != null")" = true ]'

echo "== resume: a pull request that gets nowhere"
# In a filter, resumed(STEP; N) adds the markers of N earlier resumes at this commit.
stuck() { unfinished "def resumed(\$step; \$n): reduce range(\$n) as \$i (.; mark(\"resume-\(\$step)\"; \"${sha_a:0:12}\"; \"2026-01-04T0\(\$i):00:00Z\")); $1"; }
asks() { resumes "$nothing" && [ "$(github_changes | jq -r .change | paste -sd " ")" = "pr edit pr comment" ] && github_changes | grep -qF needs-decision; }
stuck 'resumed("judge"; 1)'
resume
check "resumed once without a verdict: once more" 'resumes "7 5 judge" && github_changes | grep -qF "2 of 2"'
resume
check "resumed twice without a verdict: the owner is asked" asks
stuck 'judged("tester"; "test:failed") | rejected(1) | mark("next-step"; '"\"${sha_a:0:12}\""'; "2026-01-03T01:00:00Z") | resumed("implement"; 2)'
resume
check "resumed twice without new commits: the owner is asked" asks
stuck 'resumed("judge"; 2) | .issues += [{number: 8, labels: ["in-progress"]}] | .pull_requests += [{number: 9, head: "claude/issue-8", base: "develop"}]'
resume
check "and the next pull request gets its turn" 'resumes "9 8 judge"'
stuck 'resumed("judge"; 2) | judged("tester"; "test:failed") | judged("reviewer"; "review:ok")'
resume
check "a verdict since then is progress" 'resumes "7 5 implement"'
stuck 'mark("resume-judge"; "000000000000"; "2026-01-02T00:00:00Z") | mark("resume-judge"; "000000000000"; "2026-01-02T01:00:00Z")'
resume
check "so are new commits" 'resumes "7 5 judge"'
stuck 'resumed("judge"; 2) | .pull_requests[0].comments += [{body: "Try again", created_at: "2026-01-05T00:00:00Z"}]'
resume
check "a comment by the owner starts the count again" 'resumes "7 5 judge" && github_changes | grep -qF "1 of 2"'
stuck 'resumed("judge"; 2) | .pull_requests[0].comments[0].author = "mallory"'
resume
check "a marker someone else wrote does not count" 'resumes "7 5 judge"'

echo "== resume: which pull request"
unfinished '.issues += [{number: 3, labels: ["in-progress"]}] | .pull_requests += [{number: 6, head: "claude/issue-3-2", base: "develop"}]'
resume
check "the oldest first" 'resumes "6 3 judge"'
unfinished '.issues += [{number: 3, labels: ["in-progress"]}] | .pull_requests += [{number: 6, head: "claude/issue-3", base: "develop", labels: ["needs-decision"]}]'
resume
check "not one that waits for the owner: the next one" 'resumes "7 5 judge" && says "#6 is left alone: a question waits"'
unfinished 'judged("tester"; "test:passed") | judged("reviewer"; "review:ok")'
resume
check "not a finished one" 'resumes "$nothing" && silent'
# left_alone WHAT FILTER
left_alone() { unfinished "$2"; resume; check "not $1" 'resumes "$nothing" && silent'; }
left_alone "a draft" '.pull_requests[0].draft = true'
left_alone "one from a fork" '.pull_requests[0].fork = true'
left_alone "one into another branch" '.pull_requests[0].base = "master"'
left_alone "a human's, on another branch" '.pull_requests[0] += {head: "feature/totals", body: "Fixes #5"}'
left_alone "one on a branch that only looks alike" '.pull_requests[0].head = "claude/issue-5x"'
left_alone "one whose issue waits for the owner" '.issues[0].labels += ["needs-decision"]'
left_alone "one whose issue is closed" '.issues[0].state = "closed"'
left_alone "one whose issue no run claimed" '.issues[0].labels -= ["in-progress"]'
unfinished .
resume "" 24
check "none with too little time for a round" 'resumes "$nothing" && silent && says "24 minutes left"'
resume 5
check "none when the owner gave an issue" 'resumes "$nothing" && silent'
given_github <<<'{}'
resume
check "nothing unfinished: nothing to resume" 'resumes "$nothing" && silent && [ "$(grep -v ::notice <<<"$output")" = "Nothing is left of earlier runs." ]'

echo "== resume: a claim without a pull request"
# claimed FILTER: issue 5 was claimed at 1 o'clock on January 2.
claimed() {
  yq -o=json . <<YAML | jq "def crashed(\$at): .issues[0].comments += [{author: \"$bot\", created_at: \$at, body: \"<!-- routine:release-crashed item:issue#5 rev:\(\$at) -->\"}]; $1" | given_github
labels: [needs-decision]
issues: [{ number: 5, labels: [ready-for-agent, "size:S", in-progress], labeled_at: 2026-01-02T01:00:00Z }]
YAML
}
claimed .
resume
check "it is released, without a question" 'resumes "$nothing" && [ "$(labels_of 5)" = "ready-for-agent size:S" ]'
check "one comment counts the crash, with a marker for the claim" '[ "$(gh issue view 5 --json comments --jq ".comments[].body" | grep -cxF "<!-- routine:release-crashed item:issue#5 rev:2026-01-02T01:00:00Z -->")" = 1 ] && github_changes | grep -qF "crash 1 of 2"'
NUMBER="" GITHUB_OUTPUT="$world/out" run_kit pick-issue.sh
check "and can be picked again" 'grep -qx issue=5 "$world/out"'
claimed 'crashed("2026-01-01T01:00:00Z")'
resume
check "the second crash asks the owner" '[ "$status" = 0 ] && [ "$(labels_of 5)" = "ready-for-agent size:S needs-decision" ] && github_changes | grep -qF "crash 2 of 2"'
check "the claim is released last, so the issue is never free without the question" '[ "$(github_changes | jq -r .change | paste -sd " ")" = "issue edit issue comment issue edit" ]'
claimed 'crashed("2026-01-02T01:00:00Z")'
resume
check "a claim that is counted already is only released" '[ "$(github_changes | jq -r .change)" = "issue edit" ] && [ "$(labels_of 5)" = "ready-for-agent size:S" ]'
claimed 'crashed("2026-01-01T01:00:00Z") | .issues[0].comments += [{body: "Try the old table", created_at: "2026-01-01T02:00:00Z"}]'
resume
check "a comment by the owner starts the count again" 'github_changes | grep -qF "crash 1 of 2" && [ "$(labels_of 5)" = "ready-for-agent size:S" ]'
claimed 'crashed("2026-01-01T01:00:00Z") | .issues[0].comments[0].author = "mallory"'
resume
check "a marker someone else wrote does not count" 'github_changes | grep -qF "crash 1 of 2"'
claimed '.issues += [{number: 4, labels: ["in-progress"]}]'
resume 5
check "for a given issue only that one is released" '[ "$(labels_of 5)" = "ready-for-agent size:S" ] && [ "$(labels_of 4)" = in-progress ]'
claimed .
resume "" 10
check "also with little time left" '[ "$(labels_of 5)" = "ready-for-agent size:S" ]'
keeps() { claimed "$2"; resume; check "$1" 'resumes "$nothing" && silent'; }
keeps "a human's own claim stays" '.issues[0].labeled_by = "ann"'
keeps "so does one on an issue that a human does" '.issues[0].labels += ["ready-for-human"]'
keeps "and one with an open pull request, on any branch" '.pull_requests = [{number: 7, head: "feature/totals", base: "develop", body: "Fixes #5", created_at: "2026-01-01T00:00:00Z"}]'
keeps "a pull request merged since the claim is no crash" '.pull_requests = [{number: 7, head: "claude/issue-5", base: "develop", merged_at: "2026-01-03T00:00:00Z", created_at: "2026-01-02T02:00:00Z"}]'
claimed '.pull_requests = [{number: 7, head: "claude/issue-5", base: "develop", state: "closed", created_at: "2026-01-01T00:00:00Z"}]'
resume
check "but one closed before the claim does not hide the crash" '[ "$(labels_of 5)" = "ready-for-agent size:S" ]'

echo "== resume: the run itself notices the crash"
# ended MINUTES: delivery after a session that left nothing, for example at the Claude usage limit.
ended() { : > "$world/out"; : > "$FAKE_GITHUB/changes"; NUMBER=5 BRANCH=claude/issue-5 MINUTES="$1" GITHUB_OUTPUT="$world/out" run_kit deliver.sh; }
claimed .
ended 45
check "a session stopped by the usage limit is a crash" '[ "$status" = 0 ] && [ "$(labels_of 5)" = "ready-for-agent size:S" ] && github_changes | grep -qF "crash 1 of 2"'
resume
check "which the next run does not count again" 'resumes "$nothing" && silent'
claimed 'crashed("2026-01-01T01:00:00Z")'
ended ""
check "so is a lost machine; the second crash asks the owner" '[ "$(labels_of 5)" = "ready-for-agent size:S needs-decision" ]'
claimed .
ended 0
check "a session that never started for lack of time is none" '[ "$(labels_of 5)" = "ready-for-agent size:S" ] && [ "$(github_changes | jq -r .change)" = "issue edit" ]'

echo "== resume: the workflow"
workflow="$KIT/.github/workflows/run-role.yml"
job() { yq -r ".jobs.$1" "$workflow"; }
check "a run that resumes takes no new issue" 'job planner.if | grep -qF "needs.resume.outputs.pr == '"''"'" && [ "$(yq ".jobs.planner.needs | contains([\"resume\"])" "$workflow")" = true ]'
for name in tester reviewer ci next; do
  check "$name can be the start: judge" 'job "$name.if" | grep -qF "needs.resume.outputs.step == '"'judge'"'" && [ "$(N="$name" yq ".jobs[strenv(N)].needs | contains([\"resume\"])" "$workflow")" = true ]'
done
for name in implementer-2 deliver-2; do
  check "$name can be the start: implement" 'job "$name.if" | grep -qF "needs.resume.outputs.step == '"'implement'"'"'
done
check "every job that uses what was found needs the job that finds it" '[ "$(yq -o=json -I0 .jobs "$workflow" | jq -r "to_entries[] | select((.value | tostring | contains(\"needs.resume.\")) and ([.value.needs] | flatten | index(\"resume\") | not)) | .key")" = "" ]'
check "delivery learns whether the session started" '[ "$(yq "[.jobs.deliver, .jobs.deliver-2, .jobs.deliver-3] | map(.steps[-1].env | has(\"MINUTES\")) | all" "$workflow")" = true ]'
check "a run without work still labels what a crashed run finished" '[ "$(job ready-to-merge.if)" = "\${{ !cancelled() && (needs.start.outputs.routine == '"'vet-prs' || needs.start.outputs.routine == 'resolve-issue' || needs.start.outputs.routine == 'revise-pr'"') }}" ]'
