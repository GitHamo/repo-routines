# Changelog

## v1.0.0 (unreleased)

- Seven roles: reviewer-scan, tester-issues, planner, fixer, tester-prs, reviewer-prs, cleaner.
- Reusable engine with one job per role and per-role GitHub permissions.
- Policies with per-role tools, model and turn limits; `{{placeholders}}` filled from project config.
- Contracts for label ownership, duplicate markers and run reports.
- Bootstrap script and templates for adding routines to a project.
- Kit CI: actionlint, shellcheck, policy/permission check, self-test.
