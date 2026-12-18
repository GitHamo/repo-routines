# Labels and ownership

Labels are the only shared state between routines. Each label has exactly one owner role
that may add it; a role removes a label only where this table says so. Never add, remove or
rename a label that your role does not own. Names below are this repository's actual labels.

## Issue flow

`Backlog` (open issue with none of the state labels below)
→ one type label, `{{labels.duplicate}}` or `{{labels.human}}` (triager)
→ `{{labels.verified}}` or `{{labels.needs_info}}` (tester-issues)
→ `{{labels.todo}}` (planner)
→ `{{labels.in_progress}}` (fixer, while its PR is being made)
→ closed by a merged PR (only a human merges).

| Label | Meaning | Added by | Removed by |
|---|---|---|---|
| `{{labels.needs_triage}}` | Opened by a routine, not yet looked at by tester-issues | auditor | tester-issues |
| `{{labels.type_bug}}` / `{{labels.type_feature}}` / `{{labels.type_chore}}` | What kind of issue it is; also tells tester-issues the triager has sorted it | triager | a human |
| `{{labels.duplicate}}` | Same as another issue; a comment names it. Nothing runs on it | triager | a human (who also closes it) |
| `{{labels.needs_info}}` | Cannot be verified as written; a comment says what is missing | tester-issues | tester-issues, when the issue was updated and now verifies |
| `{{labels.verified}}` | Reproduced or confirmed on the base branch, clear and focused | tester-issues | tester-issues, if it stops reproducing |
| `{{labels.size_s}}` / `{{labels.size_m}}` / `{{labels.size_l}}` | Effort estimate | planner | planner |
| `{{labels.blocked}}` | Depends on an open issue; a comment names it | planner | planner, once the blocker is closed |
| `{{labels.human}}` | Waits for your decision (is it wanted, what exactly, how to split it); a comment asks the question | triager, planner, tester-issues, fixer | a human |
| `{{labels.todo}}` | Ready for the fixer; planner keeps at most `limits.todo_wip` of these | planner; fixer when it releases a claim | fixer, when it adds in-progress |
| `{{labels.in_progress}}` | Claimed by a fixer run; a PR exists or is being made | fixer | fixer (stale claim with no branch/PR after 2 days) |
| `{{labels.source_auditor}}` | Opened by auditor | auditor | never |
| `{{labels.wontfix}}` | Will not be done | a human only | a human only |

## Pull request flow

| Label | Meaning | Added by | Removed by |
|---|---|---|---|
| `{{labels.test_passed}}` | New tests fail without the change and pass with it; suite green | tester-prs | tester-prs, after new commits |
| `{{labels.test_failed}}` | Does not resolve the issue, or breaks tests; a comment explains | tester-prs | tester-prs, after new commits |
| `{{labels.review_ok}}` | Diff is correct, safe, in scope and follows project rules | reviewer-prs | reviewer-prs, after new commits |
| `{{labels.review_changes}}` | Changes requested in a review comment | reviewer-prs | reviewer-prs, after new commits |

A PR is ready for a human when it has both `{{labels.test_passed}}` and `{{labels.review_ok}}`.
The fixer works on PRs labelled `{{labels.test_failed}}` or `{{labels.review_changes}}`, and on
unanswered human comments, before it starts any new issue.

## Human-only actions

Merging, closing issues or PRs, `{{labels.wontfix}}`, approving PRs, changing an issue's scope,
and pushing to `{{base_branch}}` or any protected branch.
