# Labels and ownership

Labels are the only shared state between routines. Each label has exactly one owner role
that may add it; a role removes a label only where this table says so. Never add, remove or
rename a label that your role does not own. Names below are this repository's actual labels.

## Issue flow

new (open issue with none of the state labels below)
→ one type label, `{{labels.duplicate}}` or `{{labels.needs_decision}}` (triager)
→ `{{labels.ready}}` or `{{labels.needs_info}}` (triager)
→ `{{labels.in_progress}}` (a kit script, while the implementer works on it and while its PR is open)
→ closed by a merged PR (only a human merges).

A human may add `{{labels.ready}}` at any point, also to an issue without a type label. The issue is
then ready, even if it still carries `{{labels.needs_triage}}` or `{{labels.needs_info}}`: do not triage
it again, and do not ask who added the label.

An architecture proposal by the auditor starts with `{{labels.needs_decision}}` instead of `{{labels.needs_triage}}`. When a
human accepts it and removes the label, it counts as new and the triager takes it like any other issue.

Every role skips an issue with `{{labels.ready_for_human}}`: do not triage, size, relabel, comment on
or work on it, whatever other labels it has. A pull request made for it is handled like any other.

The triager also skips an issue that only groups others: a parent with open sub-issues, or one with
`{{labels.planning_map}}`. Its sub-issues are the work.

A script picks the next issue, never a role. It can be picked when it has `{{labels.ready}}` and size S or M, and
no open blocker, open pull request, open sub-issues, `{{labels.planning_map}}`, `{{labels.needs_decision}}`,
`{{labels.ready_for_human}}`, `{{labels.in_progress}}`, `{{labels.duplicate}}` or `{{labels.wontfix}}`, and the owner did not postpone it. Order:
`Todo`, size, bug, number of issues waiting behind it, age. A blocker ranks as the best
issue waiting behind it. Only issues that could be picked themselves once
their blockers are closed count for that. A ready issue in `Todo` always lifts its blockers to the
same rank, unless it is a duplicate, will not be done or is part of a circle.

GitHub's blocking links decide what is blocked. A role that finds a blocker comments "Blocked by #N" with
the reason; a kit script turns that into a link and sets `{{labels.blocked}}`. It does the same for a
blocker named in the issue's own text or in a comment of a project member. A script reads that text, so start
the comment or a sentence with "Blocked by". To undo a link, also change
the text that names the blocker, or the script makes the link again.

### Backlog and Todo

`Backlog` and `Todo` are GitHub's own issue statuses, not labels. Every issue starts in `Backlog`; `Todo` is the queue of what to
work on next. A kit script keeps `limits.todo_size` issues in `Todo`, and the owner moves issues in and out as they like. A role never
changes a status. `Todo` does not make an issue ready.

The owner postpones an issue with a comment in their own words. The planner answers it with "Postponed:", and a kit script moves
the issue back to `Backlog`. It is then not picked until the owner says to go on, which the planner answers with
"Continued:", or moves it to `Todo`. No other role starts a comment with these words.

### Human steps

The implementer works unattended, with only the commands of its policy. A **human step** is a part of an issue that it
cannot do:
- install, upgrade or remove a package (Composer, npm or any other), so also any change to a lock file;
- create or see a secret, key or paid account. Code that reads one from the environment is not a human step;
- change or check a live system, or try something on a real device.

An issue with a human step is not ready, however clear it is. It is no obstacle when the step is already done on
`{{base_branch}}`, when another issue that blocks this one covers it, or when a comment of the owner says how it is dealt with.

| Label | Meaning | Added by | Removed by |
|---|---|---|---|
| `{{labels.needs_triage}}` | Opened by a routine, not yet triaged | auditor, except on architecture proposals | triager |
| `{{labels.type_bug}}` / `{{labels.type_feature}}` / `{{labels.type_chore}}` | What kind of issue it is; also shows that the triager has sorted it | triager; a kit script, on the bug about a broken base branch | a human |
| `{{labels.duplicate}}` | Same as another issue; a comment names it. Nothing runs on it | triager | a human (who also closes it) |
| `{{labels.needs_info}}` | Cannot be verified as written; a comment says what is missing | triager | triager, when the issue was updated and now verifies |
| `{{labels.ready}}` | Triage is finished, whoever finished it. The triager adds it only after confirming the issue on the base branch. It stays while the issue is worked on | triager; a kit script, on the bug about a broken base branch; a human | a human |
| `{{labels.size_s}}` / `{{labels.size_m}}` / `{{labels.size_l}}` | Effort estimate. Only S and M are picked on their own; L first needs a split, or a run for that issue | planner, when there is none; a human | a human |
| `{{labels.blocked}}` | Another open issue blocks it. Mirrors GitHub's blocking links, which decide | a kit script; a human | a kit script, once every blocker is closed; a human |
| `{{labels.needs_decision}}` | A question waits for a human (is it wanted, what exactly, how to split it, who does a human step); a comment asks it, or the text of an architecture proposal | triager, planner; auditor, on an architecture proposal it opens; a kit script that asks what blocks an issue, passes on why the implementer gave it up, or saw two runs crash on it before there was a pull request | a human |
| `{{labels.ready_for_human}}` | A human does this work | a human only | a human only |
| `{{labels.in_progress}}` | Claimed for an implementer session; a PR exists or is being made | a kit script | a kit script, when the session ends without a PR, or at the start of the next run when the earlier one crashed; on the bug about a broken base branch, when a merged PR did not help |
| `{{labels.source_auditor}}` | Opened by auditor. A kit script keeps the focus of the last audit in the description of this label, so every audit needs it | auditor | never |
| `{{labels.wontfix}}` | Will not be done | a human only | a human only |

## Pull request flow

| Label | Meaning | Added by | Removed by |
|---|---|---|---|
| `{{labels.test_passed}}` | New tests fail without the change and pass with it; suite green | tester | tester, after new commits |
| `{{labels.test_failed}}` | Does not resolve the issue, or breaks tests; a comment explains | tester | tester, after new commits |
| `{{labels.review_ok}}` | Diff is correct, safe, in scope and follows project rules | reviewer | reviewer, after new commits |
| `{{labels.review_changes}}` | Changes requested in a review comment | reviewer | reviewer, after new commits |
| `{{labels.ready_to_merge}}` | Finished: not a draft, no conflicts, CI green, tester and reviewer passed on the latest commit | a kit script; never a role | a kit script; never a role |
| `{{labels.needs_decision}}` | A question waits for a human; a comment asks it. After three rejected rounds, when two resumed runs brought no verdict or new commits, or when the implementer gives up on it. A comment by the owner starts the count of rounds again | a kit script | a human; a kit script, when `revise-pr` takes the pull request up after the owner commented |

## Human-only actions

Merging, closing issues or PRs, `{{labels.wontfix}}`, approving PRs, changing an issue's scope,
and pushing to `{{base_branch}}` or any protected branch.
