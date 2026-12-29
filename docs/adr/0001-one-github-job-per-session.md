# One GitHub job per session, without a run queue

A `resolve-issue` run can need up to ten sessions, and the self-hosted machine runs one job at a time and fails a job that waits longer than 60 minutes. We run every session as its own GitHub job, capped at 55 minutes, instead of running a whole routine in one job or building a run queue in `agent-host`. The machine frees up between sessions, so a waiting job from another project gets its turn, and each job keeps its own fixed GitHub permissions.

## Considered Options

- **One job per run**: simpler, but it holds the machine for hours and gives every role the permissions of the implementer.
- **A run queue in `agent-host`**: handles any overlap, but adds a service to maintain while schedules are already chosen not to overlap.

## Consequences

- Sessions of two projects can alternate. This is safe because each session starts from a clean checkout.
- GitHub has no loops between jobs, so the three rounds are written out in the workflow.
- Raising a session's limit above 55 minutes means raising the machine's 60-minute wait first.
