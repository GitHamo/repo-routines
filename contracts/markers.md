# Markers: never repeat work

Every comment, review and issue a routine writes ends with a hidden marker on its own line:

```
<!-- routine:ROLE item:KIND#NUMBER rev:REVISION -->
```

- `ROLE`: your role name.
- `KIND#NUMBER`: `issue#12` or `pr#34`. For a new issue opened by auditor use
  `finding:SHORT-SLUG` instead (for example `finding:outdated-guzzle`), so the same finding is
  recognised later even before it has a number.
- `REVISION`: what you looked at. For a PR, the head commit SHA (first 12 characters). For an
  issue, its `updatedAt` timestamp from `gh issue view --json updatedAt`.

Before acting on an item, look for your own latest marker on it:
- Same revision: you already handled this version. Skip it, unless this session is for this given item.
- Older revision: the item changed. Handle it again and write a new marker.
- None: handle it.

Pull requests listed in your prompt under "Pull requests for this session" are different: a script already
checked the markers. Handle each one, and do not look for markers on them; that would show you what others
said before you have a verdict. The list has the finished marker for each one: copy it.

auditor must search open **and closed** issues for its `finding:` slug before opening a new
issue, and must not reopen or duplicate a finding that a human closed. Markers written under its
old name count as its own.

Markers written under a role's earlier names still count as that role's own:

| Earlier name | Counts as |
|---|---|
| `reviewer-scan` | `auditor` |
| `tester-issues` | `triager` |
| `tester-prs` | `tester` |
| `reviewer-prs` | `reviewer` |
| `fixer` | `implementer` |

A `fixer` marker on a pull request also shows that the owner's comments before it were answered. In a comment under
the owner's name, a marker shows that a routine wrote it with the owner's token, not the owner.

A `triager` marker shows that an issue was verified only when its comment starts with an `Evidence:`
line; otherwise the issue was only sorted.

A marker of `sync-blocked` belongs to a kit script: it asked what blocks the issue, and does not
ask again. The footer of that comment names the script instead of a role.

The marker `<!-- routine:audit-leftovers -->` has no item and no revision. It is on one closed issue, in which a kit script keeps
the findings an audit had no room for. That issue is no finding and no work: every role leaves it alone.

A marker of `fill-todo` belongs to a kit script as well. It is added to a comment of the planner that starts with "Postponed:", and shows
that the issue was moved back to `Backlog` for it. Its revision names that comment: `comment-ID`.

A marker of `next-step` belongs to a kit script too: it counts one rejected round of a pull request, and
its comment says why the round was rejected. The rounds are those markers since the owner's last comment.

A marker of `release-crashed` belongs to a kit script as well: it counts one run that claimed an issue and
ended without a pull request. Its revision is the time of that claim.

A marker of `report-base` with `item:finding:broken-base-branch` is on the bug that a kit script opened because
the tests fail on the base branch. The script reuses that bug while it is open.

Markers of `resume-judge` and `resume-implement` belong to kit scripts too: each counts one time that a run
resumed the pull request at that commit, for a verdict or for new commits. A run of `revise-pr` counts as the second kind.

A marker of `answer` belongs to a kit script: that comment answers one comment of the owner on a pull request. Its
revision is not a commit, but the name of the answered comment: `comment-ID`, `review-ID` or `line-ID`. When a comment
needs no reply, the marker is added to an earlier comment of a kit script instead.

Every comment also ends with the visible footer:

```
---
_Automated by the {{repo}} **ROLE** routine_
```
