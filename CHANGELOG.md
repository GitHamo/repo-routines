# Changelog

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
