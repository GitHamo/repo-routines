#!/usr/bin/env bash
# A complete, offline world for the self-test: the fixture project, a local git remote and a fake
# GitHub (tests/fake-github/gh). Sourced by scripts/selftest.sh, which provides KIT, work and check.
#
#   new_world ROLE          fresh project, remote and empty GitHub, configured as the workflow does
#   given_github <<YAML     describe labels, issues and pull requests (see below)
#   run_kit SCRIPT ARGS     run a kit script in the project; sets $output and $status
#   github_changes          every change made on GitHub so far, one JSON object per line
#   pushed_branches         what changed on the remote since `remember_remote`
#
# given_github takes this shape. Only number, head and base are required; the rest has defaults.
#   labels: [todo]
#   issues:
#     - { number: 5, title: A, body: B, state: closed, author: ann, created_at: 2026-01-01T00:00:00Z,
#         labels: [todo], blocked_by: [4], comments: [{ author: ann, body: Hi, created_at: ... }] }
#   pull_requests:              # as an issue without blocked_by, and also:
#     - { number: 6, head: claude/5-a, base: develop, draft: true, fork: true, merged_at: ...,
#         mergeable: false, sha: ..., checks: [{ name: tests, status: completed, conclusion: failure }] }
# A pull request's sha is the tip of its head branch on the remote unless it is given. Its checks
# belong to the commit that is the sha now: push first, then describe. Later commits have none.
# shellcheck disable=SC2034  # output and status are read by the tests

: "${KIT:?}" "${work:?}"

# Nothing here may reach the network: git may only use local paths, and gh is the fake one.
export GIT_ALLOW_PROTOCOL=file GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export PATH="$KIT/tests/fake-github:$PATH"
[ "$(command -v gh)" = "$KIT/tests/fake-github/gh" ] || { echo "The fake gh is not executable; refusing to use the real one." >&2; exit 1; }
# The same locale everywhere. Without one, `grep -iF` (sync-labels.sh) crashes in Git Bash.
export LC_ALL=C.UTF-8
# jq for Windows ends lines with CR LF.
jq() { command jq "$@" | tr -d '\r'; }

person() { GIT_AUTHOR_NAME="$1" GIT_AUTHOR_EMAIL="$1@example.com" GIT_COMMITTER_NAME="$1" GIT_COMMITTER_EMAIL="$1@example.com" "${@:2}"; }

world="" remote="" project=""
new_world() {
  world="$(mktemp -d "$work/world.XXXXXX")"
  remote="$world/remote.git" project="$world/project"
  export FAKE_GITHUB="$world/github"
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
    cd "$project"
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
      | .comments |= map(known("comment"; ["author", "body", "created_at"])
          | { author: "owner", body: "", created_at: stamp($n) } + .);
    ["number", "title", "body", "state", "author", "labels", "created_at", "comments"] as $shared
    | (. // {}) | known("top-level"; ["labels", "issues", "pull_requests"])
    | { labels: (.labels // []),
        issues: (.issues // [] | map(known("issue"; $shared + ["blocked_by"]) | { blocked_by: [] } + item)),
        pull_requests: (.pull_requests // [] | map(
          known("pull request"; $shared + ["head", "base", "draft", "fork", "merged_at", "mergeable", "sha", "checks"])
          | if .head and .base then . else error("given_github: a pull request needs head and base") end
          | { draft: false, fork: false, merged_at: null, mergeable: true, sha: null, checks: [] } + item
          | .checks |= map(known("check"; ["name", "status", "conclusion"])
              | { status: "completed" } + . | { conclusion: (if .status == "completed" then "success" else null end) } + .))) }
    | .labels = (.labels + [(.issues, .pull_requests)[].labels[]] | unique | map({ name: ., color: "ededed", description: "" }))
    | ($refs | split("\n") | map(split(" ") | {(.[0]): .[1]}) | add) as $tips
    | .check_runs = [.pull_requests[] | (.sha // $tips[.head]) as $sha | .number as $n | .checks[]
        | if $sha then . + {sha: $sha} else error("given_github: pull request \($n) has checks but no commit") end]
    | del(.pull_requests[].checks)
    | ([.issues[].blocked_by[]] - [.issues[].number]) as $missing
    | if $missing == [] then . else error("given_github: blocked_by names unknown issues: \($missing)") end
  ' > "$FAKE_GITHUB/state.json"
}

# As a workflow step: the environment read-config.sh wrote, and the project as working directory.
run_kit() {
  status=0
  output="$(
    cd "$project" || exit 1
    while IFS= read -r line; do export "${line?}"; done < "$world/env"
    export RUNNER_TEMP="$world/tmp" GH_TOKEN=fake FAKE_GITHUB_REMOTE="$remote"
    bash "$KIT/scripts/$1" "${@:2}" 2>&1
  )" || status=$?
  # Also catches a call whose failure the script swallowed.
  if [ -s "$FAKE_GITHUB/unexpected" ]; then
    while IFS= read -r line; do echo "  FAIL  $1 made an unexpected GitHub call: $line"; done < "$FAKE_GITHUB/unexpected"
    : > "$FAKE_GITHUB/unexpected"
    fail=1
  fi
}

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
