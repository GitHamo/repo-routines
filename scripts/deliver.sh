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
# With PR, a further round on that pull request, or a run of revise-pr: new commits are only pushed to its branch,
# giving up asks on the pull request instead of the issue, and the claim stays, because there is a pull request.
# NUMBER is not needed then. Each .routines-out/replies/KEY.md is posted as the answer to the owner's comment KEY
# (unanswered_comments in scripts/lib.sh). When its text is only "no reply", nothing is posted: a marker in a comment
# that a kit script already wrote there keeps the comment from coming back. Both happen only after the push, so that no answer names a change that is not there.
# Pushes only BRANCH and never forces. Without PR it must be under branch_prefix. With PR it must be the branch of
# that pull request, which must be open, no draft, into the base branch, without labels.needs_decision (the script
# that took it removed an answered one), and not from release/*, hotfix/*, Dependabot or a fork; its latest commit must still be TIP, where the session started: when someone pushed or
# removed commits meanwhile, theirs stay as they are and the step fails. Never pushes to a protected branch. When it
# fails before there is a pull request, the claim is released too.
# A claim released without a pull request counts as a crash (scripts/release-crashed.sh), unless the
# implementer gave up, or MINUTES is 0: there was no time to start the session.
# Writes the step output pr: the number of the pull request to judge, or empty when nothing was pushed.
# Needs KIT, a checkout with credentials that can push, and a GH_TOKEN with issues: write, and
# pull-requests: write for a further round. PR_TOKEN opens
# the pull request (default: GH_TOKEN). BRANCH may be empty when the session never started.
set -euo pipefail
: "${KIT:?KIT is required}"
[ -n "${PR:-}" ] || : "${NUMBER:?NUMBER is required}"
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
replies=".routines-out/replies"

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
  # Only kit scripts write markers: a hidden comment in the text becomes visible.
  reason="$(sed 's/<!--/\&lt;!--/g' "$give_up_file")"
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
  echo "::notice::The session left no commits for #${given_pr:-$NUMBER}."
  if [ -z "$given_pr" ] || [ ! -d "$replies" ]; then exit 0; fi
fi

refuse() { echo "::error::Refusing to push '$branch': $1."; exit 1; }
[ -n "$prefix" ] && [ -n "$base" ] || refuse "branch_prefix and base_branch must be set"
[ "$branch" != "$base" ] || refuse "it is the base branch"
protected="$(protected_branches)"
if jq -e --arg branch "$branch" 'index([$branch]) != null' <<<"$protected" > /dev/null; then refuse "it is protected"; fi
if [ -z "$given_pr" ]; then
  [[ "$branch" == "$prefix"* ]] || refuse "it does not start with '$prefix'"
else
  answer="$(gh api "repos/$repo/pulls/$given_pr")"
  reason="$(jq -r --arg base "$base" --argjson protected "$protected" "$pr_rules"' no_push($base; $protected)' <<<"$answer" | tr -d '\r')"
  [ -z "$reason" ] || refuse "#$given_pr is left alone, because $reason"
  if jq -e --arg question "$needs_decision" '$question != "" and any(.labels[]; (.name | ascii_downcase) == ($question | ascii_downcase))' <<<"$answer" > /dev/null; then
    refuse "#$given_pr is left alone, because a question waits for the owner"
  fi
  [ "$(jq -r .head.ref <<<"$answer" | tr -d '\r')" = "$branch" ] || refuse "it is not the branch of #$given_pr"
fi

# someone_pushed: ends the step. Nothing of theirs is touched.
someone_pushed() {
  print_report "Delivery" "Someone changed the branch '$branch' of #${given_pr:-$NUMBER} while the session worked. Their commits stay, and the session's commits are not delivered. A later run starts from the new commits."$'\n'
  echo "::error::Nothing was pushed to '$branch': someone else changed it while the session worked. Their commits stay."
  exit 1
}
remote_tip() { git ls-remote origin "refs/heads/$branch" | cut -f 1; }

if [ -e "$bundle" ]; then
  if [ -n "$given_pr" ]; then
    # Also when commits were removed: a push without force would bring them back.
    [ -n "${TIP:-}" ] || refuse "TIP is required: where did the session start?"
    [ "$(remote_tip)" = "$TIP" ] || someone_pushed
  fi
  before="$(remote_tip)"
  git fetch --quiet "$bundle" "refs/heads/$branch"
  # No force: GitHub rejects the push when it would lose commits.
  if ! git push origin "FETCH_HEAD:refs/heads/$branch"; then
    if [ "$(remote_tip)" != "$before" ] || { [ -n "$before" ] && ! git merge-base --is-ancestor "$before" FETCH_HEAD; }; then someone_pushed; fi
    refuse "GitHub rejected the push, see above"
  fi
  echo "Pushed the session's commits to $branch"
  pr="$given_pr"
fi

# mark_silently MARKERS: adds them to the newest comment that says why a run works on the pull request. Nobody is notified.
mark_silently() {
  local found id
  found="$(gh api --paginate "repos/$repo/issues/$given_pr/comments?per_page=100" --jq '.[] | select(.user.login == "github-actions[bot]") | {id, body}' |
    jq -cs 'map(select(.body | test("<!-- routine:(resume-implement|next-step) item:pr#'"$given_pr"' "))) | last // empty')"
  id="$(jq -r .id <<<"$found" | tr -d '\r')"
  if [ -z "$id" ]; then echo "::warning::No comment of a kit script on #$given_pr can keep the markers."; return; fi
  gh api --method PATCH "repos/$repo/issues/comments/$id" --raw-field "body=$(jq -r .body <<<"$found" | tr -d '\r')$1" > /dev/null
}

# answer_comments: posts the session's answers to the owner's comments on the pull request, and counts them in answered.
answered=0
answer_comments() {
  local open key kind thread plain file text quote silent=""
  open="$(unanswered_comments "$given_pr")"
  while IFS=$'\t' read -r key thread plain; do
    [ -n "$key" ] || continue
    file="$replies/$key.md"
    if [ ! -s "$file" ]; then
      [ "$plain" = false ] || continue
      echo "::warning::The session left no answer to the owner's $key on #$given_pr. It stays open for the next session."
      continue
    fi
    if grep -qixE '[[:space:]]*no reply[.[:space:]]*' <<<"$(cat "$file")" && [ "$(grep -c '[^[:space:]]' "$file")" = 1 ]; then
      silent+=$'\n'"<!-- routine:answer item:pr#$given_pr rev:$key -->"
      answered=$((answered + 1))
      continue
    fi
    # Only kit scripts write markers: a hidden comment in the text becomes visible.
    text="$(sed 's/<!--/\&lt;!--/g' "$file")

<!-- routine:answer item:pr#$given_pr rev:$key -->

---
_Automated by the $repo **implementer** routine_"
    kind="${key%-*}"
    if [ "$kind" = line ]; then
      gh api --method POST "repos/$repo/pulls/$given_pr/comments/$thread/replies" --raw-field "body=$text" > /dev/null
    else
      quote="$(jq -r --arg key "$key" '.[] | select(.key == $key) | .body | [splits("\r?\n") | select(test("\\S"))][0][:200] | gsub("<!--"; "&lt;!--")' <<<"$open" | tr -d '\r')"
      gh pr comment "$given_pr" --body-file - > /dev/null <<<"> $quote

$text"
    fi
    answered=$((answered + 1))
  done < <(jq -r '.[] | [.key, .thread, .plain] | @tsv' <<<"$open" | tr -d '\r')
  [ -z "$silent" ] || mark_silently "$silent"
  echo "Handled $answered comment(s) of the owner on #$given_pr"
}
if [ -n "$given_pr" ]; then
  answer_comments
  # Answers alone bring no commits to judge, but the latest commit may still need its verdicts.
  if [ -z "$pr" ] && [ "$answered" != 0 ]; then
    sha="$(jq -r .head.sha <<<"$answer" | tr -d '\r')"
    if [ "$(judged_last tester "$given_pr" "$sha") $(judged_last reviewer "$given_pr" "$sha")" != "true true" ]; then pr="$given_pr"; fi
  fi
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
