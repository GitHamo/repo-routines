#!/usr/bin/env bash
# Delivery after an implementer session for the claimed issue NUMBER. Claude only commits; this script
# runs in another job, in a fresh checkout, with what scripts/pack-work.sh handed over
# in .routines-out. It also runs when the session failed or ran out of time.
#   - .routines-out/give-up.md exists: nothing is pushed. The issue gets labels.needs_decision and the
#     file's text as a comment, and the claim is released.
#   - .routines-out/work.bundle has commits of BRANCH: they are pushed and get one pull request, never a
#     draft. Its text comes from .routines-out/pr.md; without that file the session ended early, and the
#     text says so.
#   - otherwise the claim is released.
# With PR, a further round on that pull request: new commits are only pushed to its branch, giving up asks
# on the pull request instead of the issue, and the claim stays, because there is a pull request.
# Pushes only BRANCH, which must be under branch_prefix and not protected, and never forces. When it
# fails before there is a pull request, the claim is released too.
# A claim released without a pull request counts as a crash (scripts/release-crashed.sh), unless the
# implementer gave up, or MINUTES is 0: there was no time to start the session.
# Writes the step output pr: the number of the pull request to judge, or empty when nothing was pushed.
# Needs KIT, a checkout with credentials that can push, and a GH_TOKEN with issues: write, and
# pull-requests: write for a further round. PR_TOKEN opens
# the pull request (default: GH_TOKEN). BRANCH may be empty when the session never started.
set -euo pipefail
: "${KIT:?KIT is required}" "${NUMBER:?NUMBER is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

repo="$(config_get repo)"
export GH_REPO="$repo"
base="$(config_get base_branch)"
prefix="$(config_get branch_prefix)"
in_progress="$(config_get labels.in_progress)"
needs_decision="$(config_get labels.needs_decision)"
branch="${BRANCH:-}"
bundle=".routines-out/work.bundle"
pr_file=".routines-out/pr.md"
give_up_file=".routines-out/give-up.md"

given_pr="${PR:-}"
pr=""
counts_as_crash=true
if [ "${MINUTES:-}" = 0 ]; then counts_as_crash=false; fi
release() {
  if [ "$counts_as_crash" = true ]; then
    bash "$KIT/scripts/release-crashed.sh"
  else
    gh issue edit "$NUMBER" --remove-label "$in_progress" > /dev/null && echo "Released the claim on #$NUMBER"
  fi
}
finish() {
  local status=$?
  if [ -z "$pr" ] && [ -z "$given_pr" ] && [ -n "$in_progress" ]; then
    if ! release; then
      echo "::error::The claim on #$NUMBER could not be released. The next run of resolve-issue tries again."
      status=1
    fi
  fi
  out pr "$pr"
  exit "$status"
}
trap finish EXIT

if [ -e "$give_up_file" ]; then
  counts_as_crash=false
  if [ -n "$given_pr" ]; then
    kind=pr item="$given_pr"
    revision="$(gh api "repos/$repo/pulls/$item" --jq '.head.sha[:12]')"
  else
    kind=issue item="$NUMBER"
    revision="$(gh api "repos/$repo/issues/$item" --jq .updated_at)"
  fi
  # The label first: when the comment then fails, the item is still not picked again.
  [ -z "$needs_decision" ] || gh "$kind" edit "$item" --add-label "$needs_decision" > /dev/null
  reason="$(cat "$give_up_file")"
  # Also in the log: when the comment fails, nothing asks the question again.
  printf 'The implementer gave up #%s:\n%s\n' "$item" "$reason"
  gh "$kind" comment "$item" --body-file - > /dev/null <<EOF
${reason:-The implementer gave this up without a reason. How should it continue?}

<!-- routine:implementer item:$kind#$item rev:$revision -->

---
_Automated by the $repo **implementer** routine_
EOF
  echo "::notice::The implementer gave up #$item. The reason is in a comment there."
  exit 0
fi

if [ ! -e "$bundle" ]; then
  echo "::notice::The session left no commits for #$NUMBER: nothing delivered."
  exit 0
fi

refuse() { echo "::error::Refusing to push '$branch': $1."; exit 1; }
[ -n "$prefix" ] && [ -n "$base" ] || refuse "branch_prefix and base_branch must be set"
[[ "$branch" == "$prefix"* ]] || refuse "it does not start with '$prefix'"
[ "$branch" != "$base" ] || refuse "it is the base branch"
protected="$(yq -r '.protected_branches[]' "$(routines_config)" | tr -d '\r')"
if grep -qxF -- "$branch" <<<"$protected"; then refuse "it is protected"; fi

git fetch --quiet "$bundle" "refs/heads/$branch"
# No force: a rejected (non fast-forward) push fails the step.
git push origin "FETCH_HEAD:refs/heads/$branch"
echo "Pushed the session's commits to $branch"
if [ -n "$given_pr" ]; then
  pr="$given_pr"
  exit 0
fi

if [ -s "$pr_file" ]; then
  title="$(head -n 1 "$pr_file" | sed -E 's/^#+ *//' | tr -d '\r')"
  body="$(tail -n +2 "$pr_file")"
else
  title="$(gh api "repos/$repo/issues/$NUMBER" --jq .title) (#$NUMBER)"
  body="The implementer's session ended before it wrote a description. This pull request has the commits it left, which may be unfinished.

Fixes #$NUMBER

---
_Automated by the $repo **implementer** routine_"
fi
[ -n "$title" ] || title="$branch"
title_prefix="$(config_get pr_title_prefix)"
case "$title" in "$title_prefix"*) ;; *) title="$title_prefix: $title" ;; esac
if ! grep -qiE "\b(close[sd]?|fix(e[sd])?|resolve[sd]?):? +#$NUMBER\b" <<<"$body"; then body+=$'\n\n'"Fixes #$NUMBER"; fi

url="$(GH_TOKEN="${PR_TOKEN:-${GH_TOKEN:-}}" gh pr create --base "$base" --head "$branch" --title "$title" --body-file - <<<"$body")"
pr="${url##*/}"
echo "Opened $url"
