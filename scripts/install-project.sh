#!/usr/bin/env bash
# Runs the project's install and prepare commands before Claude starts.
# The private-packages token is visible only to these commands, never to Claude.
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

if [ -n "${PRIVATE_PACKAGES_TOKEN:-}" ]; then
  export COMPOSER_AUTH="{\"github-oauth\":{\"github.com\":\"${PRIVATE_PACKAGES_TOKEN}\"}}"
  export NODE_AUTH_TOKEN="$PRIVATE_PACKAGES_TOKEN"
fi

for step in install prepare; do
  cmd="$(config_get "commands.$step")"
  [ -n "$cmd" ] || continue
  echo "::group::$step: $cmd"
  bash -euo pipefail -c "$cmd"
  echo "::endgroup::"
done
