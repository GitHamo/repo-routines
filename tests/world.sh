#!/usr/bin/env bash
# A complete, offline world for the self-test: the fixture project, a local git remote and a fake
# GitHub (tests/fake-github/gh). Sourced by scripts/selftest.sh, which provides KIT, work and check.
#
#   new_world ROLE          fresh project, remote and empty GitHub, configured as the workflow does
#   given_github <<YAML     describe labels, issues and pull requests (see below)
#   run_kit SCRIPT ARGS     run a kit script in the project; sets $output and $status. The clock stands
#                           still at $clock, and the run may take 150 minutes, unless a test sets
#                           ROUTINES_NOW or DEADLINE
#   result NAME             a step output, when the test ran the script with GITHUB_OUTPUT="$world/out"
#   github_changes          every change made on GitHub so far, one JSON object per line
#   pushed_branches         what changed on the remote since `remember_remote`
#
# given_github takes this shape. Only number, head and base are required; the rest has defaults.
#   labels: [todo]
#   issues:
#     - { number: 5, title: A, body: B, state: closed, author: ann, created_at: 2026-01-01T00:00:00Z,
#         labels: [todo], labeled_by: ann, labeled_at: ..., blocked_by: [4], sub_issues: [3], status: Todo, milestone: 1,
#         comments: [{ author: ann, body: Hi, created_at: ..., association: MEMBER }] }
#         (the status is Backlog when none is given; null = GitHub has no statuses)
#   pull_requests:              # as an issue without blocked_by, sub_issues, status and milestone, and also:
#     - { number: 6, head: claude/5-a, base: develop, draft: true, fork: true, merged_at: ...,
#         mergeable: false, sha: ..., checks: [{ name: tests, status: completed, conclusion: failure }],
#         suites: [{ app: github-actions, status: completed, conclusion: action_required }],
#         statuses: [{ context: ci, state: pending }], closes: [5], reviews: [{ author: ann, body: Hi }],
#         review_comments: [{ author: ann, body: On this line, path: a.php, in_reply_to_id: 6001 }] }
#       (the first comment of a thread takes resolved: true)
# Its labels were set by the bot of the routines when it was created, unless labeled_by and labeled_at say more.
# reviews and review_comments take an association too; it is OWNER for the author `owner`, else NONE.
# The first comment of pull request 6 has the id 6001, the next 6002; so have its reviews and review_comments.
# closes: issues linked to it on GitHub; the text of a pull request makes no link here.
# A pull request's sha is the tip of its head branch on the remote unless it is given. Its checks,
# suites and statuses belong to the commit that is the sha now: push first, then describe. Later commits have none.
# shellcheck disable=SC2034  # output and status are read by the tests

: "${KIT:?}" "${work:?}"

# Nothing here may reach the network: git may only use local paths, and gh is the fake one.
export GIT_ALLOW_PROTOCOL=file GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export PATH="$KIT/tests/fake-github:$PATH"
[ "$(command -v gh)" = "$KIT/tests/fake-github/gh" ] || { echo "The fake gh is not executable; refusing to use the real one." >&2; exit 1; }

# jq for Windows ends lines with CR LF.
jq() { command jq "$@" | tr -d '\r'; }

person() { GIT_AUTHOR_NAME="$1" GIT_AUTHOR_EMAIL="$1@example.com" GIT_COMMITTER_NAME="$1" GIT_COMMITTER_EMAIL="$1@example.com" "${@:2}"; }

clock=1782900000   # 2026-07-01 10:00:00 UTC
world="" remote="" project=""
new_world() {
  world="$(mktemp -d "$work/world.XXXXXX")"
  remote="$world/remote.git" project="$world/project"
  export FAKE_GITHUB="$world/github" FAKE_GITHUB_REMOTE="$remote"
  mkdir "$FAKE_GITHUB" "$world/tmp"
  : > "$FAKE_GITHUB/changes"
  : > "$FAKE_GITHUB/unexpected"

  git init --quiet --bare --initial-branch=develop "$remote"
  git init --quiet --initial-branch=develop "$project"
  cp -R "$KIT/tests/fixtures/." "$project/"
  git -C "$project" add -A
  person owner git -C "$project" commit --quiet -m "Fixture project"
  git -C "$project" remote add origin "$remote"
  git -C "$project" push --quiet origin develop develop:master
  given_github <<<'{}'
  remember_remote

  (
    cd "$project" || exit 1
    ROLE="$1" RUNNER_TEMP="$world/tmp" GITHUB_ENV="$world/env" GITHUB_OUTPUT="$world/out" \
      bash "$KIT/scripts/read-config.sh" > /dev/null
  )
}

given_github() {
  yq -o=json '.' | jq --arg refs "$(remote_refs)" '
    def known($what; $keys): (keys - $keys) as $extra
      | if $extra == [] then . else error("given_github: unknown \($what) key: \($extra | join(", "))") end;
    def stamp($n): 1767225600 + $n * 3600 | todate;
    def item: .number as $n
      | { title: "Number \($n)", body: "", author: "owner", labels: [], created_at: stamp($n), comments: [],
          state: (if .merged_at then "closed" else "open" end) } + .
      | .events = ((.labeled_by // "github-actions[bot]") as $by | (.labeled_at // .created_at) as $at | .labels | map({label: ., author: $by, created_at: $at}))
      | del(.labeled_by, .labeled_at)
      | .comments |= map(known("comment"; ["author", "body", "created_at", "association"])
          | { author: "owner", body: "", created_at: stamp($n) } + .
          | { association: (if .author == "owner" then "OWNER" else "NONE" end) } + .);
    ["number", "title", "body", "state", "author", "labels", "created_at", "comments", "labeled_by", "labeled_at"] as $shared
    | (. // {}) | known("top-level"; ["labels", "issues", "pull_requests"])
    | { labels: (.labels // []),
        issues: (.issues // [] | map(known("issue"; $shared + ["blocked_by", "sub_issues", "status", "milestone"]) | { blocked_by: [], sub_issues: [], status: "Backlog" } + item)),
        pull_requests: (.pull_requests // [] | map(
          known("pull request"; $shared + ["head", "base", "draft", "fork", "merged_at", "mergeable", "sha", "checks", "suites", "statuses", "reviews", "review_comments", "closes"])
          | if .head and .base then . else error("given_github: a pull request needs head and base") end
          | { draft: false, fork: false, merged_at: null, mergeable: true, sha: null, checks: [], suites: [], statuses: [], reviews: [], review_comments: [] } + item
          | def result: { status: "completed" } + . | { conclusion: (if .status == "completed" then "success" else null end) } + .;
            .checks |= map(known("check"; ["name", "status", "conclusion"]) | result)
          | .suites |= map(known("suite"; ["app", "status", "conclusion"]) | result)
          | .statuses |= map(known("status"; ["context", "state"]))
          | def by: { association: (if .author == "owner" then "OWNER" else "NONE" end) } + .;
            .reviews |= map(known("review"; ["author", "body", "submitted_at", "association"]) | { author: "owner", body: "", submitted_at: stamp(0) } + . | by)
          | .review_comments |= map(known("review comment"; ["author", "body", "created_at", "association", "path", "in_reply_to_id", "resolved"]) | { author: "owner", body: "", created_at: stamp(0) } + . | by))) }
    | .labels = (.labels + [(.issues, .pull_requests)[].labels[]] | unique | map({ name: ., color: "ededed", description: "" }))
    | ($refs | split("\n") | map(split(" ") | {(.[0]): .[1]}) | add) as $tips
    | def of_commit($list): [.pull_requests[] | (.sha // $tips[.head]) as $sha | .number as $n | .[$list][]
        | if $sha then . + {sha: $sha} else error("given_github: pull request \($n) has \($list) but no commit") end];
      .check_runs = of_commit("checks") | .check_suites = of_commit("suites") | .statuses = of_commit("statuses")
    | del(.pull_requests[] | .checks, .suites, .statuses)
    | ([.issues[] | .blocked_by[], .sub_issues[]] - [.issues[].number]) as $missing
    | if $missing == [] then . else error("given_github: blocked_by or sub_issues names unknown issues: \($missing)") end
  ' > "$FAKE_GITHUB/state.json"
}

# As a workflow step: the environment read-config.sh wrote, and the project as working directory.
run_kit() {
  status=0
  output="$(
    cd "$project" || exit 1
    while IFS= read -r line; do export "${line?}"; done < "$world/env"
    export RUNNER_TEMP="$world/tmp" GH_TOKEN=fake ROUTINES_NOW="${ROUTINES_NOW-$clock}"
    export DEADLINE="${DEADLINE-$((ROUTINES_NOW + 150 * 60))}"
    bash "$KIT/scripts/$1" "${@:2}" 2>&1
  )" || status=$?
  # Also catches a call whose failure the script swallowed.
  if [ -s "$FAKE_GITHUB/unexpected" ]; then
    while IFS= read -r line; do echo "  FAIL  $1 made an unexpected GitHub call: $line"; done < "$FAKE_GITHUB/unexpected"
    : > "$FAKE_GITHUB/unexpected"
    fail=1
  fi
}

result() { sed -n "s/^$1=//p" "$world/out"; }

github_changes() { cat "$FAKE_GITHUB/changes"; }

remote_refs() { git -C "$remote" for-each-ref --format='%(refname:lstrip=2) %(objectname)' refs/heads; }
remote_sha() { git -C "$remote" rev-parse --verify --quiet "refs/heads/$1"; }
remember_remote() { remote_refs > "$world/refs"; }

# One line per branch: "created B", "updated B", "forced B" (commits were lost) or "deleted B".
pushed_branches() {
  local branch sha old
  while read -r branch sha; do
    old="$(sed -n "s|^$branch ||p" "$world/refs")"
    if [ -z "$old" ]; then echo "created $branch"
    elif [ "$old" = "$sha" ]; then :
    elif git -C "$remote" merge-base --is-ancestor "$old" "$sha"; then echo "updated $branch"
    else echo "forced $branch"; fi
  done < <(remote_refs)
  while read -r branch _; do
    remote_sha "$branch" > /dev/null || echo "deleted $branch"
  done < "$world/refs"
}

# The role's work: a commit in the project on the given branch, which is made if it is new.
commit_on() {
  git -C "$project" checkout --quiet "$1" 2>/dev/null || git -C "$project" checkout --quiet -b "$1"
  echo "$2" >> "$project/work.txt"
  git -C "$project" add work.txt
  person routine git -C "$project" commit --quiet -m "$2"
}

# Someone else pushes a commit to a branch; the project's checkout does not know about it.
human_pushes() {
  rm -rf "$world/human"
  git clone --quiet --branch "$1" "$remote" "$world/human"
  echo "$2" >> "$world/human/human.txt"
  git -C "$world/human" add human.txt
  person human git -C "$world/human" commit --quiet -m "$2"
  git -C "$world/human" push --quiet origin "$1"
}
