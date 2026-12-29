#!/usr/bin/env bash
# Adds routines to a project. Run from the project's root folder:
#
#   /path/to/repo-routines/bootstrap/install.sh [kit_version] [kit_repo]
#
# Defaults: kit_version = v4, kit_repo = GitHamo/repo-routines
# Needs: git, gh (logged in), yq (mikefarah v4). On Windows, run it in Git Bash.
# It never overwrites existing files, and it never handles your tokens:
# you add the secrets yourself at the end.
# Not for a project that already uses v3: follow docs/migrate-v3-to-v4.md instead.
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MAJOR=v4   # also the default of kit_version in run-role.yml
KIT_VERSION="${1:-$MAJOR}"
KIT_REPO="${2:-GitHamo/repo-routines}"

for tool in git gh yq; do
  command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 1; }
done
git rev-parse --show-toplevel >/dev/null 2>&1 || { echo "Run this from inside a git repository." >&2; exit 1; }
cd "$(git rev-parse --show-toplevel)"
REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
echo "Installing routines ${KIT_VERSION} into ${REPO}"

fill() { sed -e "s#__KIT_REPO__#${KIT_REPO}#g" -e "s#__KIT_VERSION__#${KIT_VERSION}#g" "$1"; }

write_once() {
  local src="$1" dest="$2"
  if [ -e "$dest" ]; then
    echo "  keep   $dest (already exists)"
  else
    mkdir -p "$(dirname "$dest")"
    fill "$src" > "$dest"
    echo "  create $dest"
  fi
}

write_once "$KIT/bootstrap/templates/routines.yml" ".github/workflows/routines.yml"
write_once "$KIT/bootstrap/templates/config.yml" ".routines/config.yml"
# The engine loads its scripts and roles from the major version unless it is told otherwise.
workflow=.github/workflows/routines.yml
if [ "$KIT_VERSION" != "$MAJOR" ] && grep -qF "run-role.yml@$KIT_VERSION" "$workflow" && ! grep -q "kit_version:" "$workflow"; then
  sed "s#^\( *\)kit_repository: .*#&\n\1kit_version: ${KIT_VERSION}   \# the same version as in uses:#" "$workflow" > "$workflow.new"
  mv "$workflow.new" "$workflow"
fi
mkdir -p .routines/overrides
[ -e .routines/overrides/.gitkeep ] || : > .routines/overrides/.gitkeep

echo "Creating labels (existing ones are kept, never deleted)"
export KIT
bash "$KIT/scripts/sync-labels.sh"

cat <<EOF

Done. Next steps (you do these yourself):

1. Fill in .routines/config.yml (base branch, protected branches, runtime, commands), then commit
   the new files to the default branch: GitHub starts the workflow only from there.

2. Add the Claude token as a repository secret. Create it with \`claude setup-token\`
   (valid one year), then run this and paste it when asked:
     gh secret set CLAUDE_CODE_OAUTH_TOKEN

3. Recommended: a fine-grained token for this repo only (Contents, Issues, Pull requests:
   read and write) so the pull requests of the routines trigger your CI:
     gh secret set ROUTINES_GH_TOKEN
   Without it, turn on "Allow GitHub Actions to create and approve pull requests"
   (Settings > Actions > General), or no pull request can be opened.

4. If the project installs private packages, add a read-only token for them:
     gh secret set PRIVATE_PACKAGES_TOKEN

5. If ${KIT_REPO} is private, either allow access in its settings
   (Actions > General > Access > "Accessible from repositories owned by the user")
   and add a read token:  gh secret set ROUTINES_READ_TOKEN
   or make ${KIT_REPO} public (it holds no secrets).

6. Protect your base and release branches with a ruleset (block force-push and deletion,
   require a PR). That is what really keeps routines away from them.

7. Try one routine by hand:
     gh workflow run routines.yml -f role=triage-issues

8. Nothing runs on its own yet. Let a scheduler start one routine at a time, as in step 7:
   https://github.com/${KIT_REPO}/blob/${KIT_VERSION}/README.md#schedule
EOF
