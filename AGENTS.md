# repo-routines

- Before you change a script, role, policy or workflow: "Developing the kit" at the end of `README.md`.
- Before you name something: `GLOSSARY.md`.
- Before you change how sessions are split or what may be pushed: `docs/adr/`.

What you cannot see from the files:

- Projects follow the tag `v4`, so a release reaches them at once. A merge to `main` alone does not.
- On Windows, run only the self-test parts you touched; the whole self-test takes over 10 minutes there. A pushed branch
  runs all of it in CI in about 3 minutes, with a new jq and with jq 1.6.
- This repository is public, and the projects that use it are mostly private. Keep their names, issues and settings
  out of commits, issues and docs here.
