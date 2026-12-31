---
name: scaffold-devcontainer
description: Adds a pinned Linux dev container and a Makefile of CI's checks to the standard-datasets repo, then builds it and proves every test, local Spark included, runs in it. Use when the user asks for a dev container, a reproducible local environment, or to run the datasets tests locally the way CI does. Not for the accelerator's own laptop toolchain (use setup-local-env).
metadata:
  layer: foundation
  kind: capability
  risk: writes-code
  requires: [bootstrap-datasets-repo]
---

# Scaffold a dev container

## Goal

Give the standard-datasets repo a `.devcontainer/` and a `Makefile` so that `make check` runs
exactly what CI's validate job runs, on the same Python, Java, Databricks CLI and Python packages,
on any laptop with a container runtime. It writes files into the repo and builds the image
locally; it never publishes an image, never changes CI, and never deploys anything.

## When to use

### Use when

- The user asks for a dev container, devcontainer, or Docker setup for local development or testing.
- The datasets repo's local Spark tests skip (no Java) or local results differ from CI's.
- A new person needs a working environment for the datasets repo without installing tools one by one.

### Do not use when

- The accelerator's own venv and CLI tools need setting up — use `setup-local-env` instead.
- The datasets repo does not exist yet — use `bootstrap-datasets-repo` instead (its `populate` runs this skill's scaffold step).
- The infra repo needs a container — not built yet (phase P2 of the dev-container plan).

## Inputs

### From the user

- **Workspace host** — only for the optional `make login`; the URL of their Databricks workspace.

### From the repo

- `${CLAUDE_SKILL_DIR}/templates/datasets/` — `.devcontainer/{devcontainer.json,Dockerfile,install-tools.sh,databricks-login.sh}` and `Makefile`.
- `<datasets-repo>/tool-versions` — Python, Java and Databricks CLI pins (the accelerator's copy, drift-checked).
- `<datasets-repo>/requirements-dev.txt` — the hashed lock the image installs; nothing else is pip-installed.
- The datasets repo location, through `scripts/lib/repos.sh`.

### From upstream skills

- `bootstrap-datasets-repo` — the repo, with `tool-versions` and `requirements-dev.txt`.

## Prerequisites

- [ ] The standard-datasets repo is cloned and has `tool-versions` and `requirements-dev.txt` (`bootstrap-datasets-repo`).
- [ ] A Docker-compatible runtime answers `docker info`. Recommended on macOS: `brew install colima docker docker-buildx`, then `colima start --cpu 4 --memory 6` (Spark needs more than the default 2 GB).
- [ ] The Dev Containers CLI is installed (`brew install devcontainer`), or VS Code with the Dev Containers extension.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Scaffold the files
- [ ] Step 2: Build and verify the container
- [ ] Step 3: Offer the Databricks login
- [ ] Step 4: Validate
```

### Step 1: Scaffold the files

Run (offline, idempotent, never overwrites):

```
bash ${CLAUDE_SKILL_DIR}/scaffold.sh datasets
```

It writes `.devcontainer/` and `Makefile` into the datasets repo and lists each file as `created`
or `kept`.

### Step 2: Build and verify the container

Run:

```
bash ${CLAUDE_SKILL_DIR}/scaffold.sh verify datasets
```

It builds the image (first build: several minutes; later ones reuse the cache), starts the
container, runs `make doctor` (installed tools against `tool-versions`) and `make check` (compile,
contract check, `pytest` with `REQUIRE_SPARK=1`). It fails on drift, on a failing test, or on any
skipped test. On failure, read the printed output, fix the template in this skill (not only the
copy in the repo), re-copy it, and re-run.

### Step 3: Offer the Databricks login

Only if the user wants `make bundle-validate` or `make deploy-personal`. Inside the container
(`devcontainer exec --workspace-folder <datasets-repo> make login HOST=https://<workspace-host>`,
or a VS Code terminal), the CLI prints a URL; the user opens it in their browser and the callback
reaches the container through port 8020. The token is kept in the `dbx-dev-databricks` volume, so
it survives rebuilds. The user completes the browser step; never ask for a token or password.

### Step 4: Validate

Run the checks under Verification. If any fails, return to Step 2.

## Outputs

### Files changed

- `<datasets-repo>/.devcontainer/devcontainer.json`, `Dockerfile`, `install-tools.sh`, `databricks-login.sh` — new; committed through a pull request.
- `<datasets-repo>/Makefile` — new; committed through a pull request.
- Local only: the built image and the `dbx-dev-databricks` Docker volume.

### Report to the user

- Files created or kept.
- `make doctor` lines and the `make check` result (`N passed`, and that nothing was skipped).
- How to use it: VS Code "Reopen in Container", or `devcontainer up` / `devcontainer exec ... make check`.
- Whether Databricks login was done, and that the PR for the new files is the next step.

## Verification

- `devcontainer exec --workspace-folder <datasets-repo> make -s doctor` prints only `[OK]` lines.
- `devcontainer exec --workspace-folder <datasets-repo> make -s check` reports `N passed` with no `skipped`.
- `python3 scripts/check_template_drift.py` reports no drift for `scaffold-devcontainer` files.
- After a login: `devcontainer exec --workspace-folder <datasets-repo> make bundle-validate` succeeds.

## Rules

### Always

- Change a template here first, then copy it to the repo; the drift check keeps them identical.
- Take tool versions only from `tool-versions` and Python packages only from `requirements-dev.txt`.
- Keep the image Linux (Ubuntu 24.04, the GitHub runner OS) and buildable on arm64 and amd64.
- Keep the container offline by default: `make check` needs no credentials.

### Never

- Never publish the image to a registry or point CI at it.
- Never mount host credential files (`~/.databrickscfg`, `~/.aws`) into the container; log in inside it.
- Never deploy to `dev` or `prod` from the container; only CI does (`personal` is the local target).

## Known issues

- `make login` publishes host port 8020, so only one container using it can run at a time.
- Docker Desktop needs a paid licence above certain company sizes; Colima avoids that.

## References

- `${CLAUDE_SKILL_DIR}/scaffold.sh` — execute: `datasets` writes the files, `verify datasets` builds and checks.
- `${CLAUDE_SKILL_DIR}/templates/datasets/` — read: the files written into the repo.
- [`docs/auth-standard.md`](../../../docs/auth-standard.md) — read: how logins inside a dev container fit the auth standard.
