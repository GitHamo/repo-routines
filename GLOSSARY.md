# Repo Routines

A software factory for GitHub repositories: it takes work from an idea or finding to a finished pull request. A human answers questions and merges.

## Language

### Work

**Role**:
Who does the work. One role works in one session with its own permissions.
_Avoid_: Agent, bot

**Routine**:
What gets done: one or more roles called in a fixed order.
_Avoid_: Role, job, task

**Run**:
One execution of a routine.
_Avoid_: Job, session

**Session**:
One role at work inside a run, starting fresh without memory of earlier sessions.
_Avoid_: Run

**Round**:
One pass of implementing, testing and reviewing the same pull request inside a run.
_Avoid_: Attempt, iteration

**Rejected round**:
A round after which the tester or the reviewer rejected the pull request, or CI failed because of the change. After three of them a human decides.

**Crash**:
A run that something stops before its work is done: an error, a lost machine or the Claude usage limit. A run that has no time left to start a session did not crash; a session that used up its time and left no commit counts as one. The next run resumes its pull request, or releases its issue when there is none.
_Avoid_: Failure, abort

**Time window**:
The time of day in which a project's scheduled runs happen. A run that starts inside it ends by its end.
_Avoid_: Slot, schedule

### Roles

**Auditor**:
The role that looks for problems in the whole codebase and reports them as issues.
_Avoid_: Scanner, reviewer-scan

**Focus**:
What one audit goes deep on, next to security and dependencies. It rotates through `auditor.focuses`.

**Leftover finding**:
A finding an audit had no room for. A script keeps it for the next audit; it has no issue of its own yet.
_Avoid_: Backlog

**Related repository**:
Another repository the auditor may read to compare with, such as the API that the project calls.

**Triager**:
The role that sorts new issues and shows whether they are real.
_Avoid_: tester-issues

**Planner**:
The role that sizes issues, and records what blocks them and what the owner postponed. A script picks the next one.

**Implementer**:
The only role that writes code that is kept.
_Avoid_: Fixer, developer

**Tester**:
The role that proves whether a pull request resolves its issue.
_Avoid_: tester-prs, QA

**Reviewer**:
The role that judges a pull request's diff against its issue and the project's rules.
_Avoid_: reviewer-prs

**Cleaner**:
The role that finds and removes stale routine branches.

### Issues

**Ready issue**:
An issue whose triage is finished, whether a human or the triager finished it. A bug about a broken base branch is ready from the start.
_Avoid_: Todo, verified

**Human step**:
A part of an issue that the implementer cannot do, such as adding a package, a secret or a check on a real device.
_Avoid_: Manual step

**Backlog**:
Open issues that are not chosen to be worked on next. Every issue starts here.
_Avoid_: Leftover finding

**Todo**:
The short queue of issues to work on next, filled by a script and by the owner. They and their blockers are picked before the backlog.
_Avoid_: Shortlist, ready issue, sprint

**Postponed issue**:
An issue that the owner put off in a comment. It stays in the backlog until the owner says to go on or moves it to Todo.
_Avoid_: Blocked

**Blocker**:
An open issue that must be closed before another issue can start.
_Avoid_: Dependency

**Needs decision**:
The state of an issue or pull request that waits for a human's answer.
_Avoid_: Ready for human

**Ready for human**:
The state of an issue whose work a human does. No role touches it.
_Avoid_: Needs decision

### Outcomes

**Finished pull request**:
A pull request that is not a draft, has no merge conflicts and green CI, and that the tester and the reviewer both passed on the same latest commit.
_Avoid_: Done, ready, approved
