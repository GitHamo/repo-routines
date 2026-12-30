# Spec: the Todo queue

Status: built for v4.2.0, not released.

## Goal

Every issue starts in `Backlog`. A script keeps a small queue of issues in `Todo`, and routines work on `Todo` before
`Backlog`. The owner can fill the queue by hand at any time, for example with a sprint. How fast the queue moves shows how
much the pipeline gets done.

`Backlog` and `Todo` are GitHub's own issue statuses. They are not labels and not a column of a project board.

## Behaviour

### Where it runs

A new kit script, `scripts/fill-todo.sh`, runs in the `pick` job of `resolve-issue`, after `sync-blocked.sh` and before
`pick-issue.sh`. By then the planner has set the sizes and the blocking links are up to date.

It does nothing in a run for a given issue or for the bug about a broken base branch. A run that resumes a pull request has no
`pick` job, so it does not fill the queue either.

### Top-up

1. First move newly postponed issues out of `Todo` (see "Postponed").
2. Count all open issues with status `Todo`, also those that are blocked, not ready or waiting for a decision.
3. While there are fewer than `limits.todo_size` (default 4), move an eligible issue from `Backlog` to `Todo`:
   1. first, issues with the same parent issue or milestone as an issue in `Todo`, in the usual order;
   2. then the others, in the usual order.

   Look at the theme again after each issue that is added, so an empty queue fills around its first issue.

**Eligible** means that `pick-issue.sh` could pick the issue now: ready, size S or M, no open blocker, question, pull request or
sub-issues, and so on. Both scripts use `scripts/rank-issues.jq`, so they cannot disagree. An issue that is on hold is not eligible.

### Pick order

`Todo`, size, bug, number of issues waiting behind it, age. `Todo` takes the place of the shortlist, also for blockers: a ready
issue in `Todo` lifts its blockers to the same rank.

`Todo` does not make an issue ready. An issue the owner puts there without the ready label goes through triage first.
When nothing in `Todo` can be picked, the run takes the best eligible issue outside it, so work does not stop.

### The owner's changes

- The owner may move any issue in or out, and may go above `limits.todo_size`. The script then adds nothing.
- To set a sprint: move the current issues to `Backlog` and the chosen ones to `Todo`.
- An issue moved to `Backlog` without a comment means "not now". The top-up may take it again when there is room.
- Except for a postponed issue, the script never moves an issue out of `Todo`.
- GitHub itself also moves issues: assigning a person moves one from `Backlog` to `Todo`, and a linked pull request moves it
  to `In progress` or `In review`.

### Postponed

A comment of the owner can say in free words that an issue is postponed. Understanding that takes a role; changing the status does not.

1. The planner reads new comments of the owner on open issues that are ready or in `Todo`. When one postpones the issue, it
   comments "Postponed: REASON" with its marker. When a later one says to go on, it comments "Continued: REASON".
2. `fill-todo.sh` moves a newly postponed issue from `Todo` to `Backlog`. It then adds its own marker to the planner's
   comment, also when the issue was already in `Backlog`, so each postponement is handled once.
3. A postponed issue in `Backlog` is **on hold**: it is not filled in and not picked, until "Continued:" follows or the owner moves it to `Todo`.
   The marker of step 2 shows that such a move came later, so the script leaves the issue there.

Only comments by the owner count, as `by_owner` in `scripts/lib.sh` defines it. The script checks that the planner's comment is by
`github-actions[bot]` and that a comment of the owner came before it.

A run started for a given issue works on it even when it is on hold: the owner asked for it.

## Settings and compatibility

- New: `limits.todo_size: 4`. `0` turns the top-up off; the pick order still puts `Todo` first.
- Removed: `labels.shortlist`. Projects follow the tag `v4`, so a config that still sets it must not stop the run: ignore it with a
  warning. The label itself is not deleted.
- Release note: move open issues with the shortlist label to `Todo` by hand.
- Issue statuses are in public preview. When GitHub returns no status, skip the top-up with a notice and pick in the order without `Todo`.
- When a status cannot be changed, warn and still pick.

## Files to change

- `scripts/fill-todo.sh` (new), `scripts/rank-issues.jq`, `scripts/pick-issue.sh`, `scripts/lib.sh`, which suggested `labels.shortlist` for the old `labels.todo`
- `.github/workflows/run-role.yml`: one step in `pick`. The job already has `issues: write`
- `roles/planner.md`: postponed and continued; no more shortlist
- `contracts/labels.md`, `contracts/labels.yml`, `contracts/markers.md`, `defaults.yml`, `bootstrap/templates/config.yml`
- `README.md`, `docs/migrate-v3-to-v4.md`, `CHANGELOG.md`, `GLOSSARY.md`
- `tests/pick.sh`, `tests/labels.sh`, `scripts/selftest.sh`, a new test for the queue, and `tests/fake-github/gh` for the status calls

## Acceptance

- [ ] With 1 issue in `Todo` and enough eligible ones, a run brings it to 4; with 4 or more it adds none.
- [ ] Blocked and unready issues in `Todo` count, and stay there.
- [ ] Issues with the parent or milestone of an issue in `Todo` are added before better-ranked others.
- [ ] A size M issue in `Todo` is picked before a size S bug in `Backlog`.
- [ ] A blocker in `Backlog` of a ready issue in `Todo` is picked before other issues in `Backlog`.
- [ ] When no issue in `Todo` can be picked, an eligible one in `Backlog` is.
- [ ] A postponed issue leaves `Todo` and is neither added nor picked by the next run.
- [ ] A postponed issue that the owner moves back to `Todo` stays there and can be picked.
- [ ] A comment by a stranger postpones nothing.
- [ ] A config with `labels.shortlist` still runs, with a warning.
- [ ] Without statuses from GitHub, a run picks as it did before, without the shortlist.

## Check first when building

- That the workflow's `GITHUB_TOKEN` can set a status. The documentation says that `Issues: write` is enough; it has not been tried.
- That the list of issues gives the parent issue; if not, the script needs one more call per candidate.

## Out of scope

Automatic sprints with dates, project boards, limits by effort instead of number, and setting `In progress` from the kit.
