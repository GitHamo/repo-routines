# Move a project from v3 to v4

v3 keeps working unchanged, so move one project at a time. Make steps 1 to 4 in one pull request into the
project's base branch, do step 5 right after you merge it, and keep the schedule as it is until the trial is over.

Before you start:

- Version 4 must be released: the tag `v4` exists in this repository.
- The base branch must be the project's default branch. GitHub starts the workflow only from the default branch.
- Read what is new under "v4.0.0" in the [changelog](../CHANGELOG.md). The biggest change: `revise-pr` also pushes to
  branches made by humans ([why](adr/0002-routines-push-to-human-branches.md)). Whoever works on a pull request
  keeps routines away by making it a draft.

## 1. Workflow version

Replace `.github/workflows/routines.yml` by the [v4 template](../bootstrap/templates/routines.yml). Changing only
`@v3` to `@v4` is not enough: the template has a new input `number`, the permission `statuses: read`, and a job that
removes `ready-to-merge` when a pull request gets new commits.

From the project's root (Git Bash on Windows):

```bash
sed -e 's#__KIT_REPO__#GitHamo/repo-routines#g' -e 's#__KIT_VERSION__#v4#g' \
  /path/to/repo-routines/bootstrap/templates/routines.yml > .github/workflows/routines.yml
```

The checkout of repo-routines must be at `v4`. Do not run `bootstrap/install.sh` for this: it updates the labels at once, while the project still runs v3.

Then compare with the old file (`git diff .github/workflows/routines.yml`) and carry over what you had changed there. Look at `secrets:` above
all: a project may pass a secret with another name, such as `PRIVATE_PACKAGES_TOKEN: ${{ secrets.PRIVATE_REPOS_TOKEN }}`. Without that
line the install fails, and every session with it. If it sets `kit_version`, change that to `v4` too.

## 2. Routines and other settings

Change these in `.routines/config.yml`. A run stops with an error that names the replacement when an old name is left.

| v3 | v4 |
|---|---|
| `roles_enabled` | `routines_enabled`, a list of routines; see below. Leave it out to use all six |
| `models.fixer` | `models.implementer` |
| `limits.todo_wip` | remove it |
| `labels.verified`, `labels.todo`, `labels.human` | see step 3 |

| Role in `roles_enabled` | Routine in `routines_enabled` |
|---|---|
| `auditor` | `audit-codebase` |
| `triager` | `triage-issues` |
| `planner` | none: it is part of `resolve-issue` |
| `fixer` | `resolve-issue`, and `revise-pr` for the pull requests it used to go on with |
| `tester`, `reviewer` | `vet-prs`, which runs both |
| `cleaner` | `prune-branches` |

A project that had no `fixer` should leave out `resolve-issue` and `revise-pr`: both change code.

Do not set `time_window` yet; that comes in step 7. The auditor now runs on Opus. To keep the cost of v3, set
`models: { auditor: sonnet }`.

## 3. Label mapping

Choose the names by what a label **means** in your project, not by its old key.

| v4 key | Meaning | Default name | In v3 |
|---|---|---|---|
| `ready` | Triage is finished, whoever finished it | `ready` | `verified`; also `todo` when you set that label yourself on issues that are ready for work |
| `shortlist` | Pick these ready issues first; only you set it | `shortlist` | nothing. Not the same as `todo`, which the planner filled |
| `needs_decision` | A question waits for you | `needs-decision` | `human` |
| `ready_for_human` | A human does the work; every role skips it | `ready-for-human` | nothing; `human` when you used that label for this |
| `ready_to_merge` | A finished pull request; only a script sets it | `ready-to-merge` | nothing |

All other keys keep their names and meanings. Two keys must not share one label.

A project that used the kit's own names needs no `labels:` at all. A project that had mapped its own triage labels changes them like this:

```yaml
# v3
labels:
  todo: ready-for-agent
  human: ready-for-human

# v4
labels:
  ready: ready-for-agent
  ready_for_human: ready-for-human    # the default, so you may leave it out
  # needs_decision: needs-decision    # new label, made by the label sync
  # shortlist: ""                     # only when you want no shortlist
```

## 4. Override files

Rename `.routines/overrides/fixer.md` to `implementer.md`. The other role names are those of v3. Then read every
override file again, because the work of some roles changed. Remove rules about work that a script does now:

- **implementer**: picking an issue, skipping blocked ones, setting labels, finding unanswered comments, pushing and opening the pull request.
  It only commits, and it cannot
  change labels or comment. It also works on pull requests of humans.
- **planner**: filling the `todo` queue and setting `blocked`.
- **tester** and **reviewer**: choosing pull requests and waiting for CI.

A rule to assign the pull request to someone has no place in v4: the implementer cannot do it, and no script does.

Also replace old role and label names in the comments of the config and in the documents under `docs:`. Then look at the documents that say how you
write tickets, such as `docs/agents/issue-tracker.md`: an issue that waits for another one gets `ready` **and** `blocked`.

## 5. Merge, then update the labels on issues

Merge when no routine is running. Then start the label sync and wait until that run is green:

```bash
gh workflow run routines.yml -f role=labels
```

When the merge changed `.routines/config.yml`, it has already started one; a second one does no harm.

The label sync creates the new labels and
deletes none. It renames `verified` to `ready` and `needs-human` to `needs-decision`, and issues keep a renamed label; but
only when the new name does not exist yet and is not mapped to something else.

Then go through the open issues once. v4 only picks issues with the `ready` label, and the triager does not
verify an issue again that it verified in v3, so an issue you miss here waits forever. The commands use `ready-for-agent`; put in your name for `ready`.

1. **Verified issues**, when `ready` is mapped to a label that already existed. The old label is then still there. When your v3 config had
   another name for `verified`, use that name here and below:

   ```bash
   gh issue list --label verified --limit 500 --json number --jq '.[].number' | tr -d '\r' |
     while read -r n; do gh issue edit "$n" --add-label ready-for-agent < /dev/null; done
   ```

   Keep the label `verified` until the trial is over; v3 needs it if you go back.
2. **Issues with `in-progress`** or, when you do not use it as `ready`, with your old `todo` label: v3 had removed `verified` from them. Add the ready label in the same way, with
   `--label in-progress`. Then look at each issue with `in-progress`. With an open
   pull request, leave the label: the next `resolve-issue` run goes on with it. Without one, remove `in-progress` yourself: v3 may have
   set it with your token (`ROUTINES_GH_TOKEN`), and v4 never releases a claim that looks like yours.
3. **Issues with your old `human` label**, when it is now `ready_for_human`: v3 also used it for questions. Look at each one
   (`gh issue list --label ready-for-human`). Where a routine asked something, swap the label, or every role skips the issue from now on:

   ```bash
   gh issue edit 12 --remove-label ready-for-human --add-label needs-decision
   ```

4. **Issues with `blocked` but without the ready label**, when you used `blocked` in its place. In v4 an issue has both: `ready` says that triage is
   finished, and `blocked` that it waits. Add the ready label where you triaged the issue yourself; otherwise the triager verifies it first.

5. **Issues you put on hold with `blocked`**, without an issue that blocks them: v4 does not look at the label, only at blocking links, so the triager can mark
   such an issue ready and a run can build it. Give it `needs-decision`, or `ready-for-human`, and leave out the ready label. Then no role touches it.

The label `blocked` itself needs nothing: the next `triage-issues` run turns the blockers named in text into links and corrects the label. When it finds
no blocker, it asks you one question on the issue. Verdicts of v3
count, so nothing is tested or reviewed twice, and comments that the fixer had answered are not answered again.

## 6. Trial with the old schedule

Leave the shared schedule as it is. It still starts projects by the v3 role names, and v4 accepts those:

| The schedule starts | v3 project | v4 project |
|---|---|---|
| `auditor` | auditor | `audit-codebase` |
| `triager` | triager | `triage-issues` |
| `planner` | planner | nothing; the run ends successfully |
| `fixer` | fixer | `resolve-issue` |
| `tester` | tester | `vet-prs` (tester and reviewer) |
| `reviewer` | reviewer | `revise-pr` |
| `cleaner` | cleaner | `prune-branches` |

A routine that is not in `routines_enabled` ends without changes.

Start these by hand first, one after the other, and read their reports:

```bash
gh workflow run routines.yml -f role=triage-issues
gh workflow run routines.yml -f role=vet-prs
gh workflow run routines.yml -f role=resolve-issue
```

Let the first project run like this for two weeks, without a `time_window`. A run may then take 150 minutes, longer than the
gap between two slots:

- A second run of the same project waits until the first one ends. GitHub keeps only one waiting run and cancels an older one that waits.
- On a shared self-hosted machine the jobs of two projects take turns. On `agent-host` a job that waits longer than 60 minutes fails; the next `resolve-issue` run goes on
  with what was left.

The two weeks were good when pull requests with `ready-to-merge` were really ready, no run stopped with an error you
had to fix in the config, and `needs-decision` only had questions worth asking. Then move the next project with steps 1 to 5.

**Going back:** when no routine is running, first rename the labels back that the label sync had renamed, for example
`gh label edit ready --name verified`. Then revert the pull request. In the other order the label sync of v3 makes a new, empty `verified`
first, and the rename fails.

## 7. The new schedule and time windows

When all projects that share the schedule are on v4:

1. Change the schedule to **one routine per night** for each project, under the v4 names. On `agent-host` that is `week:` in
   `image/repos.yml`. For example:

   ```yaml
   start: "01:00"
   gap_minutes: 180
   projects:
     owner/first: 0          # starts at 01:00
     owner/second: 150       # starts at 03:30
   week:
     Mon: [resolve-issue]
     Tue: [revise-pr]
     Wed: [vet-prs]
     Thu: [audit-codebase]
     Fri: [triage-issues]
     Sat: [resolve-issue]
     Sun: [prune-branches]
   ```

2. Give each project a `time_window` in `.routines/config.yml` that starts at or before its slot. The windows of projects on
   one machine must not overlap:

   ```yaml
   time_window: { start: "01:00", end: "03:30", timezone: Europe/Berlin }    # first project
   time_window: { start: "03:30", end: "06:00", timezone: Europe/Berlin }    # second project
   ```

   A run that starts inside the window ends by its end, also after a late start. A round starts only with at least 25 minutes
   left, so a short window means fewer rounds. A run you start outside the window may take 150 minutes.
3. A self-hosted machine needs time zone data for a `timezone` other than UTC (the package `tzdata`). Without it every run stops with an
   error, so check it on the machine first: `ls /usr/share/zoneinfo/Europe/Berlin`.

Optional, on a self-hosted machine: install the three new skills for the auditor (`contracts/skills.yml`).
