# repo-routines

Shared, versioned routines that keep a GitHub repository moving on a schedule: audit the code, verify
issues, take one issue at a time to a finished pull request, bring open pull requests to a finished state, and clean
up branches. You answer questions and merge.

New here? [Add routines to a project](#add-routines-to-a-project). Coming from v3?
[Move a project from v3 to v4](docs/migrate-v3-to-v4.md).

Each project runs its **own** copy on its **own** schedule with its **own** tokens. Projects
never share a run, and the shared instructions are never copied into a project: they are
checked out from this repository at a pinned version when each run starts.

Runs use GitHub Actions with Anthropic's official
[`claude-code-action`](https://github.com/anthropics/claude-code-action) and a Claude
subscription token from `claude setup-token`. Nothing is scheduled inside Claude itself.

## Routines

You start or schedule a **routine**. It calls one or more roles in a fixed order
([`contracts/routines.yml`](contracts/routines.yml)), each in its own fresh session.

| Routine | Roles, in order | Can be started for |
|---|---|---|
| `audit-codebase` | auditor | |
| `triage-issues` | triager | one issue |
| `resolve-issue` | planner, implementer, tester, reviewer | one issue |
| `revise-pr` | implementer, tester, reviewer | one pull request |
| `vet-prs` | tester, reviewer | one pull request |
| `prune-branches` | cleaner | |

```bash
gh workflow run routines.yml -f role=triage-issues              # the routine finds its own work
gh workflow run routines.yml -f role=triage-issues -f number=12 # only issue 12
```

The input is still called `role`, and the v3 role names still work: `auditor`, `triager`, `fixer`
(`resolve-issue`), `tester` (`vet-prs`), `reviewer` (`revise-pr`) and `cleaner`. A run started as
`planner` ends successfully without doing anything. A project lists the routines it uses in
`routines_enabled`; starting another one ends without changes.

Every `audit-codebase` run checks security and dependencies, and goes deep on one focus that rotates: bugs, code
smells and broken project rules, architecture, accessibility, then delivery (tests, CI, settings and documentation). `auditor.focuses`
in the config leaves some out or changes the order. `scripts/audit-focus.sh` takes the one after the last
audit's, so an extra or skipped audit does not matter. It keeps the last focus in the description of the label
`source:auditor` ("Last focus: bugs"), where you can also change it. An audit that ends early counts too. Architecture
proposals get `needs-decision`: to accept one, answer and remove the label, and the next triage takes it; to
reject it, close it, and it is not proposed again. All other findings go through triage. The label must exist, so run `role=labels` once first.

The auditor may start the project's app on the runner to show that a finding is real, with the same open toolchain as the triager and
the tester. Findings above `limits.auditor_new_issues` are not lost: `scripts/leftovers.sh` keeps them in one closed issue,
"Audit: findings without an issue yet", and the next audit looks at them first. With `auditor.related_repos` it also compares the project
with other repositories, such as the API it calls. `scripts/related-repos.sh` copies them before the session. For private ones,
`ROUTINES_READ_TOKEN` needs read access to their contents. Claude never sees that token, but it does see the files: in a public project,
list a private repository only when its behaviour may be described in public issues.

`vet-prs` tests and reviews the open pull requests whose latest commit has no verdict yet, whoever made
them; drafts, Dependabot, forks and pull requests into other branches are left alone. Then
`scripts/ready-to-merge.sh`, not Claude, looks at every open pull request and sets `ready-to-merge` on
the finished ones: both verdicts passed on the latest commit, CI green, no conflicts, not a draft. A pull
request that triggers no CI counts as green, unless `ci.required_checks` in `.routines/config.yml` names the
checks it must have. Set that when CI runs outside GitHub Actions, such as on CircleCI: it reports only once it
starts, and until then looks like no CI. Leave out a check that some pull requests never get, such as one with
path filters: they would never be finished. The script removes the label where a condition no longer
holds, at the end of each `vet-prs` run. New commits, or a change to draft, remove it at once: the
project's `routines.yml` has a small job for that. Failing CI or new conflicts remove it at the next run.

GitHub's own blocking links decide what is blocked; the label `blocked` only mirrors them, so you can
filter by it. At the end of each `triage-issues` run, `scripts/sync-blocked.sh` turns blockers that are
named only in text into links ("Blocked by #12", or a list under a heading "Blocked by", in the issue or in a
comment of a project member or routine), then sets or removes the label. An issue that has the label
without any known blocker gets `needs-decision` and one question.

`scripts/pick-issue.sh`, not Claude, picks the issue to work on: ready, size S or M, and nothing in the way
(an open blocker, pull request or sub-issue, a question for you, human work, a planning map). The order is always
the same: status `Todo`, size, bug, number of issues waiting behind it, age. A blocker takes the rank of the best
issue that waits behind it. Only issues that could be picked themselves once
their blockers are closed count for that. A ready issue in `Todo` always lifts its blockers to the same rank, even
when it is size L or waits for you. The report names the pick and why other ready issues were left out. An issue
you give skips the order and the size limit, but not the other conditions.

**The queue.** GitHub gives every new issue the status `Backlog`. Just before each pick, `scripts/fill-todo.sh` moves issues that could be
picked to `Todo`, until `limits.todo_size` (4) are there: first those with the parent issue or milestone of an issue in `Todo`, then in the
usual order. When nothing in `Todo` can be picked, the run takes the best issue outside it. You steer the queue with the status alone:

- For your own sprint, move the current issues to `Backlog` and yours to `Todo`. A full queue is left as it is, and may have more than 4.
- An issue you move to `Backlog` may come back when there is room. To keep it out, comment that it is postponed, in your own words: the
  planner notes that and the script moves it back. Comment that it can go on, or move it to `Todo`, to undo that.
- Every open issue in `Todo` counts, also one that is blocked or not ready yet. `todo_size: 0` stops the filling.
- Assigning a person to an issue in `Backlog` moves it to `Todo` as well; GitHub does that itself.

A run for one given issue, and a run that resumes a pull request, leave the queue alone.

`resolve-issue` takes one issue to a finished pull request, in up to three rounds:

1. The planner sizes ready issues and names blockers; scripts link those and pick the issue.
2. A script claims the issue (`in-progress`) and makes a new branch from the base branch. The implementer
   works there test-first and only commits.
3. `scripts/deliver.sh` pushes the commits and opens one pull request, never a draft, also when the session
   failed or ran out of time (45 minutes, or what the run has left). When the issue is too big or needs an answer, nothing is pushed: the
   issue gets the reason and `needs-decision`. Without a pull request the claim is always released.
4. The tester and the reviewer both judge the pull request, each in a fresh session, also when the
   first one rejects it.
5. The run waits up to 30 minutes for CI, then `scripts/next-step.sh` decides. When the tester or the reviewer
   rejected the pull request, or CI failed because of the change, the implementer gets all findings and goes on
   with the same pull request (steps 2 to 5 again, without a new claim). A check that also fails on the base branch,
   was cancelled or could not start does not count against the change.
6. `scripts/ready-to-merge.sh` sets the label when the pull request is finished. The remaining rounds are then skipped.

Each rejected round leaves a short comment on the pull request, which also counts it, so the count survives
across runs. After three the pull request stays open with `needs-decision`. A comment by you (the owner of the
repository, or a member of the organization that owns it) starts the count again.

A run without a given issue first looks for what an earlier run left unfinished, because it crashed or its time ran
out (`scripts/resume.sh`), and takes a new issue only when there is nothing. A run that the Claude usage limit stops counts as a crash.

- The oldest open pull request of such a run goes on where it stopped: at the tester when its latest commit has no
  verdict, at the implementer when it was rejected. Rounds already used still count. Drafts, pull requests that are
  finished or have `needs-decision`, and those whose issue is closed, waits for you or lost `in-progress`, are left alone.
- Each resume leaves a short comment on the pull request. When two brought no verdict or no new commits, it gets
  `needs-decision` and the next one gets its turn. A comment by you starts the count again.
- An issue that was claimed but never got a pull request is released and can be picked again. Each such crash
  leaves a comment on the issue. After two it gets `needs-decision`; a comment by you starts the count again.
  A claim that you made yourself, by setting `in-progress`, stays.

`revise-pr` brings one open pull request to a finished state, whoever made its branch. `scripts/pick-pr.sh` takes the
oldest one that needs work, or the one you give: you left a comment without an answer, it has conflicts, its CI fails
because of the change, or the tester or the reviewer rejected its latest commit. Then the implementer, the tester and the
reviewer work on it in the same rounds as in `resolve-issue`.

- A comment by you gets one answer that says what changed, or why not: comments, reviews with text and comments on a
  line. Comments that need no reply get none. One that only says "LGTM", "thanks" or the like, or that is in a resolved thread, starts
  no work at all; of the others the implementer decides if there is something to answer, such as when a developer settled it already. As above, "you" is also any member of the organization. The implementer writes the answers, and
  `scripts/deliver.sh` posts them after it pushed the commits.
- Conflicts are solved by merging the base branch in, never by rebasing. When some are left after both passed it, another round follows.
- Left alone: drafts, pull requests into other branches, from `release/*`, `hotfix/*`, Dependabot, forks or a protected
  branch, and those with `needs-decision`. When you comment after that label was set, the next run goes on and removes it.
  Make your pull request a draft while you work on it, and no routine pushes to it.
- `scripts/deliver.sh` checks all of this again just before it pushes, and never forces. When someone changed the branch while
  the session worked, nothing is pushed, their commits stay, and the run fails and says so.
- Each run leaves a short comment that says why it took the pull request. When two runs brought no new commits, it gets `needs-decision`.
- A pull request without a verdict on its latest commit is the work of `vet-prs`, not of this routine.

Before it picks an issue, a run tests the newest base branch with your `commands.test` and `commands.test_js`, whatever CI
says. A command that fails runs once more. After two failures in a row a script opens one ready bug with the end of the
output, or reuses the open one, and the run works on that bug instead of its normal pick. While that bug waits for you
(at size L, or after you closed its pull request) or for the merge of its pull request, no new issue is taken. Known forms of secrets and the values in your `.env` files are removed from
the output, but no filter knows every secret: keep them out of your test output. The base branch is not tested when you gave an issue, without a
test command, or with 25 minutes or less left; the run then says so. The tests may take up to 30 minutes; when they do
not end in time, the run goes on without a result. When the install command fails, the run stops: no session could work then.

A run may take 150 minutes. With a `time_window` in `.routines/config.yml`, a run that starts inside the window
ends by its end instead, also after a late start:

```yaml
time_window: { start: "01:00", end: "05:00", timezone: Europe/Berlin }
```

A round starts only with at least 25 minutes left, also when its job had to wait for the machine. No session gets more time than the run has left; the last 5
minutes are kept for the scripts that push commits and decide. What the implementer committed is pushed also
when time runs out.

Delivery and the wait always run on `ubuntu-latest`, also in a project with its own machine: nothing a session
left behind can then reach the token that pushes, and CI may need that machine meanwhile. In a private repository
this uses some of your GitHub Actions minutes.
Without the secret `ROUTINES_GH_TOKEN` the new pull request starts no CI in GitHub Actions, and then counts as
green, unless `ci.required_checks` is set.

## Roles

| Role | Does | GitHub access |
|---|---|---|
| `auditor` | Checks security, dependencies and one rotating focus, runs the app to prove findings, opens at most `limits.auditor_new_issues` evidenced issues per run and keeps the rest for the next | read code, write issues |
| `triager` | Sorts new issues (type label, `duplicate`, or a question for you), then reproduces them → `ready` / `needs-info` | read code, write issues |
| `planner` | Sizes ready issues that have no size, suggests a split for size L, and records blockers | write issues |
| `implementer` | One given issue → commits for one PR; or one given PR → more commits and answers to your comments; or a question for you | read code (a separate kit job pushes the commits and opens the PR), write issues |
| `tester` | New tests fail without the change, pass with it → `test:passed` / `test:failed` | write PRs |
| `reviewer` | Reviews the diff against its target → `review:ok` / `review:changes` | write PRs |
| `cleaner` | Lists every branch already merged into the base or a protected branch, with a delete link. Deletes stale `claude/` branches only when `cleaner.delete` is true | write code (branch deletion) |

Routines never merge, approve, close, or push to the base branch. Those stay yours.
How the roles hand work to each other is defined in [`contracts/labels.md`](contracts/labels.md).

## Layout

```
.github/workflows/run-role.yml     reusable engine: one job per session, each with the fixed permissions of its role
.github/actions/run-role/          composite action: runtime, prompt, tool list, Claude run
.github/actions/setup-project/     composite action: PHP, Node and the dependencies of the project
.github/workflows/kit-ci.yml       lints and tests this repository
roles/<role>.md                    what each role does (generic, {{placeholders}} for project facts)
policies/<role>.yml                hard limits: tools, turns, GitHub permissions, labels
contracts/                         shared rules: routines, labels and ownership, markers, report format
docs/migrate-v3-to-v4.md           how a project moves from v3 to v4
docs/adr/                          decisions and their reasons; GLOSSARY.md explains the words
defaults.yml                       default project config (incl. the models table); projects override only what differs
scripts/                           engine scripts + check-policies.sh + selftest.sh
bootstrap/install.sh               adds routines to a project
bootstrap/templates/               the project's routines.yml and config.yml starting points
tests/fixtures/                    a fake project used by selftest.sh
tests/fake-github/gh               a fake GitHub command line for selftest.sh
tests/world.sh                     sets up the fake GitHub and a local git remote for a test
tests/*.sh                         the tests that use them, run by selftest.sh
```

## What a project contains

```
.github/workflows/routines.yml     the only workflow: runs a routine (by hand or from a scheduler), syncs labels when the config changes, and removes ready-to-merge on new commits
.routines/config.yml               branches, runtime, commands, label names, limits
.routines/overrides/<role>.md      optional extra rules for one role in this project
```

Plus repository secrets: `CLAUDE_CODE_OAUTH_TOKEN` (required on GitHub's machines; not needed on a
self-hosted runner where `claude` is signed in), and optionally
`ROUTINES_GH_TOKEN`, `PRIVATE_PACKAGES_TOKEN`, `ROUTINES_READ_TOKEN`.

## How a run works

1. A scheduler (or you) starts the project's `routines.yml`, passing the routine in the input `role`.
2. It calls `run-role.yml@<version>`. Its first job, `start-run.sh`, refuses an unknown or unbuilt routine and
   ends the run when the project has not enabled it. Then only that routine's sessions run, each as its own
   job of at most 55 minutes with its role's GitHub permissions, and never longer than the run has left.
3. Each job checks out the project, then this kit at the same version into `.routines-kit/`
   (excluded from git, so it can never be committed).
4. `read-config.sh` merges `defaults.yml` with the project's config and stops if it uses old names.
5. PHP/Node are set up from the config (on a self-hosted runner: `use-php`/`use-node`, see below);
   roles that need them get dependencies installed. The
   private-packages token is visible only during install, never to Claude.
6. `build-prompt.sh` assembles: run facts → policy → contracts → role → effective config →
   project docs → project overrides. Project text adds detail; the policy says it can't loosen limits.
7. `build-args.sh` takes the model from the config's `models:` table and turns the policy into `--model`, `--max-turns`, `--allowedTools`, `--disallowedTools`,
   filling `{{commands.test}}`-style placeholders and dropping tools the project hasn't configured.
8. `claude-code-action` runs Claude Code with that prompt and those tools, then Claude writes its report.

Order of authority: **the kit's policy, then the project's facts, then the project's extra rules.**

## Self-hosted runner contract

By default every role runs on GitHub's own machines (`ubuntu-latest`). A project can send its
routines to its own server instead with one line in `.routines/config.yml`:

```yaml
runner: home-cloud      # the label your self-hosted runner registers with
```

The project's `routines.yml` reads that line and passes `["self-hosted","home-cloud"]` to the
engine. A runner that accepts these jobs must provide:

- **The label** named in `runner:`, registered on that repository.
- **`use-php <version>`** on `PATH`: makes that PHP the one later steps see (by adding its
  folder to `$GITHUB_PATH`), and fails clearly if the version isn't installed. Composer must work
  with whichever PHP is selected.
- **`use-node <version>`** on `PATH`: selects or checks the Node major version the same way.
- **`git`, `gh`, `jq` (1.6 or newer) and `yq` (mikefarah v4)**, which the engine scripts and roles use.
- **Time zone data** (the package `tzdata`), when a project sets a `time_window` with a time zone other than UTC.
- **Private repositories**, or public ones that meet every point of [Public repositories](#public-repositories).
- **Optionally, a signed-in `claude` command.** If the project sets no `CLAUDE_CODE_OAUTH_TOKEN`
  secret, the engine runs `claude -p` on the runner with that machine's own Claude login instead
  of `claude-code-action`. The machine's managed Claude Code settings then also apply to routines.
- **Optionally, the skills in `contracts/skills.yml`** in the signed-in user's `~/.claude/skills/`.
  Policies allow them with `Skill(<name>)`, and the role files say when to use them. They are
  installed once on the machine, so projects carry nothing. A role works without them: the role
  text says to carry on if a skill is missing.

On a self-hosted runner the engine skips `setup-php` and `setup-node` and calls `use-php` and
`use-node` instead. Everything else, roles, policies and permissions, is identical.
`agent-host` (its `actions-runner` service) is one implementation of this contract.

### Public repositories

On a public repository strangers can open pull requests, whose workflows could run code on a self-hosted runner, and write
issues and comments, which sessions read. So close it to them first, in its settings on GitHub:

1. **Pull requests** (Settings > General > Features): only collaborators may open them.
2. **Fork pull requests** (Settings > Actions > General): require approval for all external contributors. Never approve a run
   you did not read.
3. **Issues and comments** (Settings > Moderation options > Interaction limits): collaborators only. GitHub ends this limit
   after six months at most, so renew it.
4. **The runner itself** must refuse every job that the owner did not start from the default branch, for example in its
   job-started hook. This is the point that holds when a setting above changes.

The kit checks what it can: a run of a public repository stops before any session when someone from outside wrote an issue, a pull
request, a comment or a review there (`scripts/check-outsiders.sh`). Text that arrives while a run is busy is not noticed, so
the settings still matter.

Everyone can read the run logs of a public repository, with all that a session prints.

## Add routines to a project

From the project's root (Git Bash on Windows), with `git`, `gh` and `yq` installed:

```bash
/path/to/repo-routines/bootstrap/install.sh v4
```

It creates `routines.yml`, `.routines/config.yml` and the labels, and never overwrites a file. Then it prints the remaining
steps:

1. Fill in the config: `base_branch`, `protected_branches`, `runtime` and `commands`. Every key and its default is in
   [`defaults.yml`](defaults.yml). Commit the new files to the default branch; GitHub starts the workflow only from there.
2. Add the secrets yourself. Without `ROUTINES_GH_TOKEN`, turn on "Allow GitHub Actions to create and approve pull
   requests" (Settings > Actions > General), or no pull request can be opened.
3. Protect your base and release branches with a ruleset.
4. Try one routine: `gh workflow run routines.yml -f role=triage-issues`. An issue with the label `ready` can then be
   taken by `resolve-issue`.
5. Set up a schedule.

A project that already uses v3 follows the [migration guide](docs/migrate-v3-to-v4.md) instead.

### Schedule

The workflow has no `schedule:`, because GitHub's own scheduler can run hours late. Any scheduler that can start a workflow
will do, such as `agent-host` or a cron job on a machine where `gh` is signed in. Start one routine per night, for example:

```
0 1 * * 1,6  gh workflow run routines.yml -R owner/project -f role=resolve-issue
0 1 * * 2    gh workflow run routines.yml -R owner/project -f role=revise-pr
0 1 * * 3    gh workflow run routines.yml -R owner/project -f role=vet-prs
0 1 * * 4    gh workflow run routines.yml -R owner/project -f role=audit-codebase
0 1 * * 5    gh workflow run routines.yml -R owner/project -f role=triage-issues
0 1 * * 0    gh workflow run routines.yml -R owner/project -f role=prune-branches
```

A project runs one routine at a time; a second one waits. When projects share a machine, give each its own `time_window`.

## Versioning

Tag releases (`v1.0.0`) and move a major tag (`v1`) along with compatible releases. Projects pin
the major tag in the `uses:` ref of `routines.yml` (`kit_version` is optional and defaults to the
current major). To pin an exact version, set both to it; `install.sh v4.0.0` does. Breaking changes to config keys, labels or role behaviour get a new major tag, and each project
moves when you choose, through a normal PR.

### Publishing a release

Releases come as a git bundle (`repo-routines-v<Version>.bundle`) when they are built in a session
that cannot push tags. On your computer, keep `release.ps1` next to the repo folders and run:

```
.\release.ps1 repo-routines 4.0.0
```

It finds the bundle (next to the script or in Downloads), fast-forwards `main`, tags the version,
pushes, moves the major tag (`v4`) and lists the tags on GitHub. It stops without changing anything
if the bundle is missing, the working tree is dirty or the tag already exists. Wait for kit CI to be
green before projects move to the new version.

## Developing the kit

```bash
scripts/check-policies.sh   # job permissions == the role's policy; routines call their roles in order
scripts/selftest.sh         # prompts, tool lists and scripts against tests/fixtures, without network
scripts/selftest.sh delivery fake-github   # only some parts; a role name is also a part
```

A test of a script describes GitHub in YAML, runs the script and reads back what it changed; see
`tests/world.sh` and `tests/deliver.sh`. The fake `gh` knows only the calls listed at its top:
any other call fails the test, so add it to `tests/fake-github/gh` when a script starts to use it.

Both run in `kit-ci.yml`, together with actionlint and shellcheck. When you change a role's
GitHub access, change `policies/<role>.yml` and its sessions in `run-role.yml` together.

## Limits to know

- Routines work from GitHub state, so a run that starts late or is skipped just finds its input later.
- The implementer never pushes itself: its token can only read the code. `scripts/deliver.sh` runs in the next
  job, pushes its branch, never forced: a new one under `branch_prefix`, or the branch of the open pull request it works on. It opens a new PR from `.routines-out/pr.md`. No
  session gets `ROUTINES_GH_TOKEN`. That also keeps the implementer working where `git push` needs an approval nobody can give.
- Pushes made with the built-in Actions token don't start other workflows, so the implementer's PRs only
  trigger CI when the project sets `ROUTINES_GH_TOKEN`.
- Tool rules in policies stop Claude's commands; branch rulesets on the project are what truly
  protect the base and release branches.
- The subscription token lasts a year and shares your plan's usage limits with your other Claude use.
