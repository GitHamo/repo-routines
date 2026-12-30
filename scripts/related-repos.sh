#!/usr/bin/env bash
# Copies the repositories in auditor.related_repos to .routines-related/OWNER/NAME, so that the auditor can compare
# this project with, for example, the API it calls. Only the files of the default branch, without git data.
# READ_TOKEN must be able to read them; only this script sees it, never Claude. A repository that cannot be read is
# a warning: the audit goes on without it. Writes the step output repos ("a/b c/d"). Needs KIT.
set -euo pipefail
: "${KIT:?KIT is required}"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$KIT/scripts/lib.sh"

rm -rf .routines-related

# In the environment, so that the token is in no command line and in no file. Without the empty helper, git on a
# self-hosted runner would use the login of the person who owns the machine.
export GIT_TERMINAL_PROMPT=0 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=""
if [ -n "${READ_TOKEN:-}" ]; then
  GIT_CONFIG_VALUE_1="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$READ_TOKEN" | base64 | tr -d '\r\n')"
  export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_1=http.extraheader GIT_CONFIG_VALUE_1
fi

copied=""
while IFS= read -r name; do
  [ -n "$name" ] || continue
  if ! [[ "$name" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || [[ "$name" == */. || "$name" == */.. ]]; then
    echo "::error::auditor.related_repos: '$name' is not OWNER/NAME"; exit 1
  fi
  if git clone --quiet --depth 1 --no-tags "${GITHUB_SERVER_URL:-https://github.com}/$name.git" ".routines-related/$name" < /dev/null; then
    rm -rf ".routines-related/${name:?}/.git"
    copied+="${copied:+ }$name"
  else
    rm -rf ".routines-related/${name:?}"
    echo "::warning::Could not read the related repository $name. A private one needs the secret ROUTINES_READ_TOKEN with read access to its contents."
  fi
done < <(yq -r '(.auditor.related_repos // [])[]' "$(routines_config)" | tr -d '\r')

out repos "$copied"
echo "Related repositories: ${copied:-none}"
