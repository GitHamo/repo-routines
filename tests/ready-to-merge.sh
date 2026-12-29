#!/usr/bin/env bash
# When a pull request is finished, so that scripts/ready-to-merge.sh sets or removes its label.
# Sourced by scripts/selftest.sh.
# shellcheck disable=SC2016,SC2034,SC2154  # checks are eval'd strings; world.sh sets world, project and output

bot='github-actions[bot]'
sha_a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
sha_b=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

echo "== ready to merge: finished pull requests"
new_world tester
# A finished pull request; $1 changes it.
finished_pr() {
  : > "$FAKE_GITHUB/changes"
  yq "$1" <<YAML | given_github
labels: [ready-to-merge]
pull_requests:
  - number: 7
    head: ann/a
    base: develop
    sha: $sha_a
    labels: ["test:passed", "review:ok"]
    comments: [{ author: "$bot", body: "<!-- routine:tester item:pr#7 rev:${sha_a:0:12} -->" }]
    reviews: [{ author: "$bot", body: "<!-- routine:reviewer item:pr#7 rev:${sha_a:0:12} -->" }]
    checks: [{ name: tests }, { name: docs, conclusion: skipped }]
    suites: [{ app: github-actions }]
    statuses: [{ context: external, state: success }]
YAML
  MERGEABLE_WAIT=0 run_kit ready-to-merge.sh
}
pr='.pull_requests[0]'
labelled() { gh pr view 7 --json labels --jq '[.labels[].name] | contains(["ready-to-merge"])'; }
is_finished() { finished_pr "$2"; check "$1" '[ "$status" = 0 ] && [ "$(labelled)" = true ]'; }
# Not finished: the label is not set, and removed when the pull request already had it.
not_finished() {
  finished_pr "$2"
  check "not finished: $1" '[ "$status" = 0 ] && [ -z "$(github_changes)" ] && grep -q "^- #7 not finished: " <<<"$output"'
  finished_pr "$2 | $pr.labels += [\"ready-to-merge\"]"
  check "  and it loses the label" '[ "$status" = 0 ] && [ "$(labelled)" = false ]'
}
is_finished "all conditions met: gets the label" .
check "only that label changes" '[ "$(github_changes | jq -c "[.change, .add_labels, .remove_labels]")" = "[\"pr edit\",[\"ready-to-merge\"],[]]" ]'
is_finished "still finished: keeps the label" "$pr.labels += [\"ready-to-merge\"]"
check "without any change" '[ -z "$(github_changes)" ]'
is_finished "no CI at all counts as green" "del($pr.checks, $pr.suites, $pr.statuses)"
is_finished "a suite that another app never starts is ignored" "$pr.suites += [{\"app\": \"some-app\", \"status\": \"queued\"}]"
is_finished "verdicts written by v3 count" "$pr.comments[0].body |= sub(\"routine:tester\", \"routine:tester-prs\") | $pr.reviews[0].body |= sub(\"routine:reviewer\", \"routine:reviewer-prs\")"
not_finished "a draft" "$pr.draft = true"
not_finished "into another branch" "$pr.base = \"master\""
not_finished "conflicts" "$pr.mergeable = false"
not_finished "GitHub does not say if there are conflicts" "$pr.mergeable = null"
not_finished "no verdict of the tester" "$pr.labels -= [\"test:passed\"]"
not_finished "the tester rejected it" "$pr.labels += [\"test:failed\"]"
not_finished "the tester passed an older commit" "$pr.comments = []"
not_finished "no verdict of the reviewer" "$pr.labels -= [\"review:ok\"]"
not_finished "the reviewer rejected it" "$pr.labels += [\"review:changes\"]"
not_finished "the reviewer passed an older commit" "$pr.reviews = []"
not_finished "new commits" "$pr.sha = \"$sha_b\""
not_finished "someone else wrote the marker" "$pr.comments[0].author = \"mallory\""
not_finished "the passed verdict was for a commit that was taken back" "$pr.comments += [{\"author\": \"$bot\", \"created_at\": \"2026-06-01T00:00:00Z\", \"body\": \"<!-- routine:tester item:pr#7 rev:${sha_b:0:12} -->\"}]"
not_finished "a comment only quotes a marker" "$pr.comments[0].body |= \"Someone wrote: \" + ."
not_finished "a failed check" "$pr.checks[0].conclusion = \"failure\""
not_finished "a cancelled check" "$pr.checks[0].conclusion = \"cancelled\""
not_finished "a check that is still running" "$pr.checks[0].status = \"in_progress\""
not_finished "a workflow that waits to start" "$pr.checks = [] | $pr.suites[0].status = \"queued\""
not_finished "a workflow that waits for approval" "$pr.checks = [] | $pr.suites[0].conclusion = \"action_required\""
not_finished "a failed commit status" "$pr.statuses[0].state = \"failure\""
not_finished "a pending commit status" "$pr.statuses[0].state = \"pending\""

yq -i '.ci.required_checks = ["tests", "external"]' "$world/tmp/routines-config.yml"
is_finished "the required checks are green, one a check run and one a commit status" .
not_finished "no required check has a result yet" "del($pr.checks, $pr.suites, $pr.statuses)"
not_finished "one required check has no result yet" "del($pr.statuses)"
not_finished "only a check with a similar name has a result" "$pr.statuses[0].context = \"external-2\""
yq -i '.ci.required_checks = "external"' "$world/tmp/routines-config.yml"
not_finished "a single name instead of a list counts too" "del($pr.statuses)"
yq -i 'del(.ci)' "$world/tmp/routines-config.yml"

finished_pr "$pr.labels += [\"ready-to-merge\"] | .pull_requests += [$pr | .number = 8 | .head = \"b\" | .labels = [\"test:passed\", \"review:ok\"]]"
check "each pull request is decided on its own" '[ "$(github_changes)" = "" ] && grep -q "^- #7 finished" <<<"$output" && grep -q "^- #8 not finished" <<<"$output"'

two_stale=".pull_requests += [$pr | .number = 6 | .draft = true | .labels += [\"ready-to-merge\"]] | $pr.draft = true | $pr.labels += [\"ready-to-merge\"]"

# GitHub does not answer one question.
mkdir "$world/bin"
cat > "$world/bin/gh" <<'GH'
#!/usr/bin/env bash
if [[ "$*" == *"$GITHUB_IS_DOWN_FOR"* ]]; then echo "HTTP 502" >&2; exit 1; fi
exec "$KIT/tests/fake-github/gh" "$@"
GH
chmod +x "$world/bin/gh"
for question in /comments /reviews /check-runs /check-suites /status /pulls/7; do
  PATH="$world/bin:$PATH" GITHUB_IS_DOWN_FOR="$question" finished_pr "$pr.labels += [\"ready-to-merge\"]"
  check "no answer about $question: loses the label and the job fails" '[ "$status" != 0 ] && [ "$(labelled)" = false ]'
done
PATH="$world/bin:$PATH" GITHUB_IS_DOWN_FOR="edit 6 " finished_pr "$two_stale"
check "a label that cannot be changed does not keep the others stale, and the job fails" '[ "$status" != 0 ] && [ "$(labelled)" = false ]'
