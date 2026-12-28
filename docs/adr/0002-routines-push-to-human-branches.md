# Routines may push to pull request branches made by humans

Until v3, routines pushed only to branches under `claude/`. From v4, `revise-pr` also pushes to branches made by humans, because the owner wants every open pull request brought to a finished state, not only those a routine opened. The old limit protected human work completely; the safeguards below replace it.

## Consequences

- Draft pull requests are left alone: a draft means a human is still working on it.
- Only pull requests into the base branch count. `release/*`, `hotfix/*`, Dependabot and fork pull requests are skipped.
- Pushes are never forced. If a human pushed in the meantime, the routine's push fails and the human's work stays.
- Conflicts are solved by merging the base branch in, never by rebasing.
- `prune-branches` still deletes only branches under `claude/`.
