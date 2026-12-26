#!/usr/bin/env bash
# Merges defaults.yml with the project's .routines/config.yml, checks the role,
# and writes step outputs: enabled, php, php_extensions, node, needs_install, display_report, run_claude.
set -euo pipefail
: "${ROLE:?ROLE is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

project="${PROJECT_CONFIG:-.routines/config.yml}"
policy="$KIT/policies/$ROLE.yml"
[ -f "$project" ] || { echo "::error::Missing $project in this repository"; exit 1; }
[ -f "$policy" ] || { echo "::error::No policy for role '$ROLE'"; exit 1; }
[ -f "$KIT/roles/$ROLE.md" ] || { echo "::error::No role file for '$ROLE'"; exit 1; }

unset ROUTINES_CONFIG
cfg="$(routines_config)"
echo "ROUTINES_CONFIG=$cfg" >> "${GITHUB_ENV:-/dev/null}"
export ROUTINES_CONFIG="$cfg"

# Names from before v3.0.0 would be ignored silently, so stop and say what to change.
old=""
for pair in tester-issues:triager tester-prs:tester reviewer-prs:reviewer; do
  name="${pair%%:*}"
  if [ -f ".routines/overrides/$name.md" ] ||
     [ "$(NAME="$name" yq -r '((.roles_enabled // []) + ((.models // {}) | keys)) | any_c(. == strenv(NAME))' "$cfg")" = true ]; then
    old+=" $name -> ${pair#*:};"
  fi
done
if [ -n "$old" ]; then
  echo "::error::Role names changed in kit v3. Update roles_enabled, models and .routines/overrides/:$old"
  exit 1
fi

enabled="$(ROLE="$ROLE" yq -r '(.roles_enabled // []) | any_c(. == strenv(ROLE))' "$cfg")"

out() { printf '%s=%s\n' "$1" "$2" >> "${GITHUB_OUTPUT:-/dev/stdout}"; }
out enabled "$enabled"
out php "$(yq -r '.runtime.php // ""' "$cfg")"
out php_extensions "$(yq -r '(.runtime.php_extensions // []) | join(", ")' "$cfg")"
out node "$(yq -r '.runtime.node // ""' "$cfg")"
out needs_install "$(yq -r '.runtime.install // false' "$policy")"
out display_report "$(yq -r '.report.step_summary // false' "$cfg")"
# A report-only cleaner needs no Claude: scripts/merged-branches.sh writes its report.
run_claude=true
if [ "$ROLE" = cleaner ] && [ "$(yq -r '.cleaner.delete' "$cfg")" != true ]; then run_claude=false; fi
out run_claude "$run_claude"

if [ "$enabled" != "true" ]; then
  echo "::notice::Role '$ROLE' is not in roles_enabled for this repository; skipping."
  exit 0
fi

# Commit identity for this job only (environment, not --global): a self-hosted runner may share
# its home folder with a person's own Claude Code and git setup.
if [ -n "${GITHUB_ENV:-}" ]; then
  git_name="$(yq -r '.git.user_name' "$cfg" | tr -d '\r\n')"
  git_email="$(yq -r '.git.user_email' "$cfg" | tr -d '\r\n')"
  {
    echo "GIT_AUTHOR_NAME=$git_name"
    echo "GIT_COMMITTER_NAME=$git_name"
    echo "GIT_AUTHOR_EMAIL=$git_email"
    echo "GIT_COMMITTER_EMAIL=$git_email"
  } >> "$GITHUB_ENV"
fi

echo "Role '$ROLE' enabled for $(yq -r '.repo' "$cfg") (base branch $(yq -r '.base_branch' "$cfg"))"
