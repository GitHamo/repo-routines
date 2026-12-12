#!/usr/bin/env bash
# Adds routines to a project. Run from the project's root folder:
#
#   /path/to/repo-routines/bootstrap/install.sh [kit_version] [kit_repo]
#
# Defaults: kit_version = v1, kit_repo = GitHamo/repo-routines
# Needs: git, gh (logged in), yq (mikefarah v4). On Windows, run it in Git Bash.
# It never overwrites existing files, and it never handles your tokens:
# you add the secrets yourself at the end.
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KIT_VERSION="${1:-v1}"
KIT_REPO="${2:-GitHamo/repo-routines}"

for tool in git gh yq; do
  command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 1; }
done
git rev-parse --show-toplevel >/dev/null 2>&1 || { echo "Run this from inside a git repository." >&2; exit 1; }
cd "$(git rev-parse --show-toplevel)"
REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
echo "Installing routines ${KIT_VERSION} into ${REPO}"

# A per-repo minute (7..52) so several repos don't all start at the same time.
MINUTE=$(( $(printf '%s' "$REPO" | cksum | cut -d' ' -f1) % 46 + 7 ))

fill() { sed -e "s#__KIT_REPO__#${KIT_REPO}#g" -e "s#__KIT_VERSION__#${KIT_VERSION}#g" -e "s#__M__#${MINUTE}#g" "$1"; }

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
mkdir -p .routines/overrides
[ -e .routines/overrides/.gitkeep ] || : > .routines/overrides/.gitkeep

echo "Creating labels (existing ones are updated, never deleted)"
merged="$(mktemp)"
# shellcheck disable=SC2016
yq eval-all '. as $item ireduce ({}; . * $item)' "$KIT/defaults.yml" .routines/config.yml > "$merged"
while IFS= read -r key; do
  name="$(KEY="$key" yq -r '.labels[strenv(KEY)]' "$merged")"
  color="$(KEY="$key" yq -r '.[strenv(KEY)].color' "$KIT/contracts/labels.yml")"
  desc="$(KEY="$key" yq -r '.[strenv(KEY)].description' "$KIT/contracts/labels.yml")"
  gh label create "$name" --color "$color" --description "$desc" --force >/dev/null
  echo "  label  $name"
done < <(yq -r 'keys | .[]' "$KIT/contracts/labels.yml")
rm -f "$merged"

cat <<EOF

Done. Next steps (you do these yourself):

1. Fill in .routines/config.yml (runtime, commands, base branch), then commit both new files.

2. Add the Claude token as a repository secret. Create it with \`claude setup-token\`
   (valid one year), then run this and paste it when asked:
     gh secret set CLAUDE_CODE_OAUTH_TOKEN

3. Recommended: a fine-grained token for this repo only (Contents, Issues, Pull requests:
   read and write) so the fixer's PRs trigger your CI:
     gh secret set ROUTINES_GH_TOKEN

4. If the project installs private packages, add a read-only token for them:
     gh secret set PRIVATE_PACKAGES_TOKEN

5. If ${KIT_REPO} is private, either allow access in its settings
   (Actions > General > Access > "Accessible from repositories owned by the user")
   and add a read token:  gh secret set ROUTINES_READ_TOKEN
   or make ${KIT_REPO} public (it holds no secrets).

6. Protect your base and release branches with a ruleset (block force-push and deletion,
   require a PR). That is what really keeps routines away from them.

7. Try one role by hand before trusting the schedule:
     gh workflow run routines.yml -f role=planner
EOF
