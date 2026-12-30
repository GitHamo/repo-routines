# Changelog

## v4.2.1

- An issue in `Todo` that blocks others is now picked by the best size and bug of what waits behind it, as in `Backlog`. Before, a size M
  issue that blocks many could wait behind each new size S issue.

## v4.2.0

- **A queue with GitHub's own issue status.** Every issue starts in `Backlog`. Before each pick, a script fills `Todo` up to the new setting
  `limits.todo_size` (4), and issues in `Todo` are picked first. You can fill it yourself, for example with a sprint: a full queue is left alone.
- Comment on an issue that it is postponed, and the next run that picks an issue moves it back to `Backlog` and leaves it there until you say to go on
  or move it to `Todo`.
- `labels.shortlist` is gone: `Todo` replaces it. A config that still sets it gets a warning. Move open issues with that label
  to `Todo` yourself; the label is not deleted.

## v4.1.0

- The auditor may start the project's app and write throwaway scripts, to show that a finding is real. It gets the same toolchain as
  the triager and the tester, still without the permission to push, and up to 150 turns instead of 80.
- Two more focuses rotate: `accessibility` and `delivery` (tests, CI, settings, documentation). So each focus now comes
  back after five audits instead of three. The new setting `auditor.focuses` leaves some out.
- Findings above the limit of an audit are kept for the next one, in one closed issue that a script writes.
- New setting `auditor.related_repos`: repositories the auditor may read to compare, such as the API a project calls. Private ones need
  `ROUTINES_READ_TOKEN` with read access to them.

## v4.0.3

- The triager no longer calls an issue ready when a part of it is a **human step**: a new or changed package, a secret or
  account, a live system or a real device. It asks you with `labels.needs_decision`, names the step and suggests a small issue
  for it. The planner does the same for issues that you marked ready yourself, and the implementer gives up before it writes code.

## v4.0.2

- A session that did not do its work no longer ends green: a run fails when Claude did not start, or when the tester or the
  reviewer left no valid verdict on a pull request it got.
- Public repositories may use a self-hosted runner, once they are closed to strangers (README, "Public repositories"). A run
  of a public repository stops before any session when someone from outside wrote there.

## v4.0.1

- `resolve-issue` and `audit-codebase` failed on a machine with jq 1.6, such as Debian 12: that version refuses variables named
  `$end` and `$label`. Kit CI now also runs the self-test with jq 1.6.

## v4.0.0

Breaking: role and label names changed. A run and the label sync stop with an error that names the
replacement when a project still uses an old name in `models:`, `labels:`, `limits:`
or `.routines/overrides/`. `docs/migrate-v3-to-v4.md` lists every step to move a project.

- You start a **routine** instead of a role. The input `role` keeps its name and takes `audit-codebase`,
  `triage-issues`, `resolve-issue`, `revise-pr`, `vet-prs` or `prune-branches`. The v3 role names still start the matching routine, and `planner`
  ends successfully without doing anything.
- New optional input `number`: `triage-issues` and `resolve-issue` can be started for one given issue,
  `vet-prs` and `revise-pr` for one given pull request.
- `roles_enabled` is replaced by `routines_enabled`, a list of routines (default: all). A config that
  still sets the old one stops the run.
- Every session is its own job, limited to 55 minutes (the triager had 80, the auditor 45, the cleaner 20).
- `fixer` is now **implementer**, without the permission to push. Markers written under all earlier role
  names still count.
- `labels.verified` is now `labels.ready`: triage is finished, whether you or the triager finished it.
  Its default name is `ready`; the label sync renames an existing `verified`. A project that uses its
  own label, such as `ready-for-agent`, maps it here.
- `labels.todo` is replaced by `labels.shortlist`, a separate, optional label that only you set: ready
  issues to pick before all others. Set it to `""` for no shortlist. The planner no longer fills a
  queue, and `limits.todo_wip` is gone: remove it. Add the ready label to open issues that carry `todo` or
  `in-progress`: v3 removed `verified` from them.
- `labels.human` is split. `labels.needs_decision` means that a question waits for you;
  `labels.ready_for_human` means that a human does the work, and every role skips the issue.
- `vet-prs` runs the tester and then the reviewer, each in its own session, on pull requests a script
  chose. They form their verdict before they read comments, and no longer wait for CI. Without a pull
  request to judge, Claude is not started.
- New label `labels.ready_to_merge` for finished pull requests. No role sets it: a script does, at the end
  of `vet-prs`, and removes it when a condition no longer holds.
- The project's `routines.yml` must also grant `statuses: read`, and has a new job that removes
  `ready-to-merge` as soon as a pull request gets new commits or becomes a draft. Take both from the template.
- GitHub's blocking links decide what is blocked, and `labels.blocked` mirrors them. A script does this at
  the end of `triage-issues`: it turns a blocker named only in text ("Blocked by #12", or a list under such
  a heading) into a link, sets and removes the label, and asks one question about an issue with the label
  but without a known blocker. The planner no longer touches the label.
- A script picks the next issue: shortlist, size, bug, number of issues waiting behind, age; a blocker takes the
  rank of the best issue behind it, and a shortlisted issue always lifts its blockers. Issues that block each other in a circle are reported. Used by
  `resolve-issue`.
- New setting `ci.required_checks`, for CI outside GitHub Actions: a pull request is not finished, and the wait for CI
  goes on, until each named check has a result.
- The tester also sees CI that reports commit statuses, such as CircleCI. Its job now has `statuses: read`.
- `resolve-issue` takes one issue through planner, implementer, tester and reviewer in one run, waits for CI and
  sets `ready-to-merge` when the pull request is finished.
- A rejected pull request goes back to the implementer with all findings, for up to three rounds. Failing CI
  counts as a rejection, unless the same check also fails on the base branch. The count belongs to the pull
  request and is kept in comments of a script; a comment by the owner starts it again. After the third rejection
  the pull request stays open with `needs-decision`.
- A `resolve-issue` run without a given issue first resumes the oldest unfinished pull request of an earlier run,
  at the tester or at the implementer; after two resumes without result it gets `needs-decision`. A claimed issue without a pull request is released; after two such crashes
  it gets `needs-decision`. A run stopped by the Claude usage limit is a crash too.
- `resolve-issue` tests the base branch with the project's own commands before it picks an issue. When a command
  fails twice in a row, it opens one ready bug with the output, or reuses the open one, and works on that first.
- **Routines may now push to branches made by humans** (`docs/adr/0002-routines-push-to-human-branches.md`). `revise-pr` takes the oldest open pull request
  with an unanswered comment by the owner, conflicts, failing CI or a rejected verdict, whoever made its branch, and
  brings it to finished in up to three rounds. It answers the comments by the owner that need a reply, and solves conflicts by merging the
  base branch in. Drafts, pull requests into other branches, `release/*`, `hotfix/*`, Dependabot, forks and protected
  branches are left alone; delivery refuses them too, never forces, and pushes nothing when someone changed the branch
  meanwhile. To keep it off, leave `revise-pr` out of `routines_enabled`. Routines still delete only branches under `branch_prefix`.
- New setting `time_window` (`start`, `end`, `timezone`): a run that starts inside it ends by its end. Any
  other run may take 150 minutes. A round starts only with 25 minutes left, and no session gets more time
  than the run has left. A self-hosted machine needs time zone data for a `timezone` other than UTC.
- The implementer gets its issue from a script, which also claims it and makes the branch. It no longer picks,
  sets labels or works on open pull requests. Delivery also pushes the commits of a session that ended early,
  and always releases the claim when there is no pull request.
- The implementer's token can only read the code. Delivery is a job of its own on `ubuntu-latest`.
- `ROUTINES_GH_TOKEN` is used only to push and to open pull requests; no session gets it any more.
- The planner sizes only ready issues without a size, and keeps the sizes you set. It still looks for blockers
  of the others.
- New setting `labels.planning_map` (default `wayfinder:map`): issues that only plan others are never picked.
- The triager leaves planning maps and parents with open sub-issues alone: their sub-issues are the work.
- **auditor**: every audit covers security and dependencies plus one focus that rotates: bugs, code smells and rule
  violations, architecture. The description of the label `labels.source_auditor` remembers the last one, so that
  label must exist (run `role=labels`) and must have a name: with `""` the audit stops. Architecture proposals get `needs-decision` instead of `needs-triage`. The auditor runs on Opus
  (was Sonnet; set `models: { auditor: sonnet }` to keep it).
- Three more optional skills to install on the host, for the auditor: `codebase-design`, `code-review` and
  `improve-codebase-architecture` (`contracts/skills.yml`). Without them it still works.
- The label sync no longer fails on existing labels in Git Bash on Windows.
- `bootstrap/install.sh` installs v4 by default. With an exact version, such as `v4.0.0`, it also sets `kit_version`, so that
  the engine and its scripts have the same version; before, the scripts came from the major tag.

## v3.0.0

Breaking: projects must move `uses:` from `v2` to `v3` and use the new role names.

- **triager** now also does the work of `tester-issues`: it first sorts new issues (at most
  `limits.triage_per_run`), then reproduces sorted ones (at most `limits.items_per_run`) and marks them
  `verified` or `needs-info`. One run instead of two. It has the tools of `tester-issues`, runs on
  Sonnet (was Haiku), and has 150 turns and 80 minutes for both parts. `tester-issues` is gone.
- `tester-prs` is now **tester** and `reviewer-prs` is now **reviewer**. Their work has not changed.
- Markers written under the old names still count, so nothing is tested or reviewed twice.
- `triage.gate` is gone: the triager always sorts an issue before it verifies it. A project config that
  still sets it is unaffected, and the line can be removed.
- A role must be in `roles_enabled` by its exact name; before, part of a name also matched. A run stops
  with an error when a project still uses an old name in `roles_enabled`, `models:` or
  `.routines/overrides/`.
- In a project: change `@v2` to `@v3` in `routines.yml`; in `roles_enabled` and `models:`, remove
  `tester-issues` and rename the other two; rename or merge files in `.routines/overrides/`.
- On agent-host: remove the `tester-issues` slot of each project and rename the other two at the same
  time as the project moves to `v3`.

## v2.9.0

- cleaner: the report is now one table of every branch, whatever its prefix or age, whose code is
  already in `base_branch` or one of `protected_branches`, each with a link to delete it. Branches
  with an open PR or commits that are not merged yet are left out.
- The table is made by `scripts/merged-branches.sh`. With `cleaner.delete: false` the cleaner no
  longer starts Claude. What `cleaner.delete: true` may delete has not changed.

## v2.8.1

- `report.step_summary: true` now also works on a self-hosted runner that uses its own Claude login.
  Before, the setting was ignored there and the report was only in the job log.

## v2.8.0

- Testers use the machine they run on. tester-issues and tester-prs may now build, install packages
  and run anything through `npm`, `npx`, `node`, `php`, `composer` and `./vendor/bin/`, and tester-prs
  may write throwaway tests. They must run every check the issue asks for that the machine can do.
  They still cannot commit or push, and their GitHub token stays read-only for code.
- New optional command `commands.build` (e.g. `npm run build`), for the testers and the fixer. The
  fixer may now also run `commands.browser`.
- tester-prs rebuilds on the PR head before browser tests. Before, they ran on the base branch's assets.
- tester-prs reads CI with `scripts/pr-checks.sh`, which needs only `checks: read`. `gh pr checks`
  failed with the Actions token.

## v2.7.0

- auditor: the number of issues already open no longer stops it. The only limit is
  `limits.auditor_new_issues` (10) new issues per run. `limits.untriaged_max` is gone; a project
  config that still sets it is unaffected, and the line can be removed.

## v2.6.1

- Fixer: read a PR's checks with `gh pr checks <number>`. Asking `gh pr list` for check status needs
  a permission the Actions token does not have, so that call failed ("Resource not accessible by
  integration") and the fixer could not tell whether a PR's checks had failed.

## v2.6.0

- The fixer no longer pushes or opens PRs itself. On a machine where `git push` needs approval (the
  home-cloud box) a scheduled run cannot give it, so the fixer's push was denied. Now Claude only
  commits and writes the PR text to `.routines-out/pr.md`; a new step after the run
  (`scripts/deliver.sh`) pushes the branch and opens the PR. It pushes only a branch that starts with
  `branch_prefix`, never forced, never the base branch, and only when `pr.md` exists. The fixer
  policy now disallows `git push *` and `gh pr create *`.

## v2.5.0

- reviewer-prs now runs on Sonnet; no role uses Opus by default (the `opus` value is still allowed
  in `models:`).
- Skills: policies can allow `Skill(<name>)`. The skills a role may use are installed once on the
  host, not in projects (list in `contracts/skills.yml`; agent-host v1.7.0 installs it). Allowed:
  tester-issues `diagnosing-bugs`, tester-prs `tdd`, fixer `tdd`, `diagnosing-bugs` and `pr` (the
  PR body format). A skill never widens a role's tool rules. Kit CI fails if a policy allows a skill
  that is not listed.

## v2.4.1

- Docs only: how to publish a release with `release.ps1`; `kit_version` is described as optional.

## v2.4.0

- New optional command `commands.browser` (one command, e.g. `npx playwright test`). Only
  tester-issues and tester-prs may run it; the other roles still cannot start a browser. Empty
  means no browser tests. The project needs `@playwright/test` and a Playwright config that
  starts its own app (the agent-host image ships Playwright 1.66.0 with headless Chromium).

## v2.3.0

- New role **triager** (Haiku): sorts issues nobody has sorted yet before they are tested. Marks
  duplicates (`duplicate`, never closes), adds one type label (`type:bug`, `type:feature`,
  `type:chore`), or asks for your decision when unsure. tester-issues now takes only sorted
  issues (`triage.gate: true`) and skips duplicates. Add `triager` to `roles_enabled`.
- auditor: no small fixed cap any more. It opens issues while fewer than `limits.untriaged_max`
  (10) `needs-triage` issues are open, at most `limits.auditor_new_issues` (10) per run.
  `limits.reviewer_new_issues` is gone; remove it from project configs.
- Models now live in one table, `models:` in defaults.yml (policies keep tools and turn limits).
  fixer moves to Sonnet; reviewer-prs stays the only Opus role.
- The kit's default name for the `human` label is now `needs-decision` (was `needs-human`);
  label sync renames the old label in place. Projects that set their own name keep it.
- Label sync is a role: `role: labels` in run-role.yml. Projects no longer need a separate
  `routines-labels.yml`; the project's `routines.yml` runs it when `.routines/config.yml` changes.
- `kit_version` is optional (default `v2`), so a project names the kit version only in `uses:`.
- The project template takes the role as free text, so new roles need no project change.
- Backward compatible: project workflows from v2.0 keep working until they are updated.

## v2.2.0

- Models per role, chosen for the work and to save usage. Opus only where judgment on code
  matters most; Haiku for light, reversible work.
  - opus: reviewer-prs, fixer (off by default)
  - sonnet: auditor, tester-issues, tester-prs (were opus)
  - haiku: planner, cleaner (were sonnet)
- A project can still override any role with `models:` in `.routines/config.yml`.

## v2.1.2

- tester-issues must run every issue, and read the code too: a run that shows the issue occurs
  (failing test, missing behaviour, outdated report) plus reading for the files and cause.
  Reading alone never verifies an issue, whatever its kind. If it cannot be run here, the issue
  stays `needs-info` and the comment says what is missing. Evidence lines are now just `ran` or
  `not run`.

## v2.1.1

- tester-issues now tries to run every issue first, not only bugs: a failing test for a bug, a test
  that shows missing behaviour for a feature request. Frontend issues are rendered with the
  project's own JS test setup or a browser; if the project has none, the comment says so.
  Reading the code is the stated fallback.

## v2.1.0

- tester-issues now starts every comment with an `Evidence:` line (reproduced / code reading only
  / not run). A bug can only be `verified` after it was run and failed; reading the code counts
  only for missing behaviour and refactors. A bug that cannot be run here (for example it needs a
  browser) gets `needs-info` instead of `verified`.

## v2.0.0

Breaking: projects must move `uses:` and `kit_version` from `v1` to `v2`.

- `reviewer-scan` is now `auditor` (it scans the whole codebase and opens issues; it reviews no
  change). Its label `source:reviewer` is now `source:auditor`. Issues and markers from before the
  rename (`source:reviewer`, `routine:reviewer-scan`) still count as the auditor's own.
- Projects no longer use GitHub's `schedule:`. The bootstrap template has only `workflow_dispatch`
  with a `role` input; agent-host starts each role at its time.
- In a project: rename `reviewer-scan` to `auditor` in `roles_enabled`, in `models:` and in any
  `.routines/overrides/` file, then run the labels workflow once to create `source:auditor`.

## v1.2.1

- On a self-hosted runner's own login, roles start with no MCP servers and no claude.ai
  connectors (`--strict-mcp-config`, `ENABLE_CLAUDEAI_MCP_SERVERS=false`), so tools the machine
  allows for interactive sessions never reach a scheduled run.

## v1.2.0

- `CLAUDE_CODE_OAUTH_TOKEN` is optional. Without it, a self-hosted runner with a signed-in
  `claude` runs the role with `claude -p` and its own login.
- The commit identity is set per job through environment variables, no longer with
  `git config --global`, so a runner that shares its home with a person leaves their git setup alone.

## v1.1.0 (unreleased)

- New project setting `runner:` to run routines on a self-hosted runner label instead of GitHub's machines.
- `run-role.yml` takes a `runs_on` input (JSON) used by every job.
- On self-hosted runners the composite action uses `use-php` / `use-node` instead of setup-php / setup-node.
- Project template: the `pick` job reads `runner:` from `.routines/config.yml` and passes the runner along.
- README: "Self-hosted runner contract".

## v1.0.0 (unreleased)

- Seven roles: reviewer-scan, tester-issues, planner, fixer, tester-prs, reviewer-prs, cleaner.
- Reusable engine with one job per role and per-role GitHub permissions.
- Policies with per-role tools, model and turn limits; `{{placeholders}}` filled from project config.
- Contracts for label ownership, duplicate markers and run reports.
- Bootstrap script and templates for adding routines to a project.
- Kit CI: actionlint, shellcheck, policy/permission check, self-test.
