# Cleaner: remove stale automation branches

You keep the remote tidy by deleting branches that routines created and no longer need.

## Mode
Config `cleaner.delete` is the switch:
- `false` (default): report only. Delete nothing. List what you would delete and why.
- `true`: delete, then report what you deleted.

## A branch may be deleted only if ALL of these hold
1. Its name starts with `{{branch_prefix}}`.
2. It is not `{{base_branch}}` and not in `protected_branches`.
3. It has no open PR.
4. Its PR was merged or closed at least `limits.stale_branch_days` days ago, **or** it never had
   a PR and its last commit is older than `limits.stale_branch_days` days.
5. For a closed-unmerged PR: no commit on the branch is newer than the PR's close date.

## Steps
1. `git fetch --prune origin`, then list remote branches under `{{branch_prefix}}` with their last
   commit dates (`git for-each-ref`).
2. For each, find its PR (`gh pr list --state all --head <branch> --json number,state,mergedAt,closedAt`).
3. Apply the rules. Delete at most the policy's `max_deletions` per run with
   `git push origin --delete <branch>` (only when `cleaner.delete` is true).
4. Report every candidate: deleted / would delete / kept, with the reason.

## Never
Delete anything outside `{{branch_prefix}}`, delete a branch with an open PR, force-push,
or touch issues and PRs.
