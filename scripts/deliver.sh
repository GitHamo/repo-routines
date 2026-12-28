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
# Pushes only BRANCH, which must be under branch_prefix and not protected, and never forces. When it
# fails before there is a pull request, the claim is released too.
# Writes the step output pr: the number of the pull request, or empty.
# Needs KIT, a checkout with credentials that can push, and a GH_TOKEN with issues: write. PR_TOKEN opens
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

pr=""
finish() {
  local status=$?
  if [ -z "$pr" ] && [ -n "$in_progress" ]; then
    if gh issue edit "$NUMBER" --remove-label "$in_progress" > /dev/null; then echo "Released the claim on #$NUMBER"; else
      echo "::error::The claim on #$NUMBER could not be released: remove the label '$in_progress' yourself."
      status=1
    fi
  fi
  out pr "$pr"
  exit "$status"
}
trap finish EXIT

if [ -e "$give_up_file" ]; then
  updated="$(gh api "repos/$repo/issues/$NUMBER" --jq .updated_at)"
  # The label first: when the comment then fails, the issue is still not picked again.
  [ -z "$needs_decision" ] || gh issue edit "$NUMBER" --add-label "$needs_decision" > /dev/null
  reason="$(cat "$give_up_file")"
  # Also in the log: when the comment fails, nothing asks the question again.
  printf 'The implementer gave up #%s:\n%s\n' "$NUMBER" "$reason"
  gh issue comment "$NUMBER" --body-file - > /dev/null <<EOF
${reason:-The implementer gave this issue up without a reason. How should it continue?}

<!-- routine:implementer item:issue#$NUMBER rev:$updated -->

---
_Automated by the $repo **implementer** routine_
EOF
  echo "::notice::The implementer gave up #$NUMBER. The reason is on the issue."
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
