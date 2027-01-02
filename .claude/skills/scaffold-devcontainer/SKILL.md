---
name: scaffold-devcontainer
description: Adds a pinned Linux dev container and a Makefile of CI's checks to the standard-datasets or infra repo, then builds it and proves CI's checks pass in it. Use when the user asks for a dev container, a reproducible local environment, or to run either repo's tests, Terraform checks or security scan locally the way CI does. Not for the accelerator's own laptop toolchain (use setup-local-env).
metadata:
  layer: foundation
  kind: capability
  risk: writes-code
  requires: [bootstrap-infra-repo, bootstrap-datasets-repo]
---

# Scaffold a dev container

## Goal

Give the standard-datasets repo and the infra repo each a `.devcontainer/` and a `Makefile` so
that `make check` runs what CI runs, on the same pinned tools and Python packages, on any laptop
with a container runtime: for datasets, CI's validate job (Spark included); for infra,
`terraform fmt`, an offline `terraform validate` and the Checkov gate of `security-scan.yml`. It
writes files into the repo and builds the image locally; it never publishes an image, never
changes CI, and never deploys or applies anything.

## When to use

### Use when

- The user asks for a dev container, devcontainer, or Docker setup for local development or testing.
- The datasets repo's local Spark tests skip (no Java) or local results differ from CI's.
- Terraform fmt, validate or the Checkov gate fail in CI but not locally, or a read-only local
  `terraform plan` is wanted without installing Terraform and the AWS CLI on the laptop.
- A new person needs a working environment for either repo without installing tools one by one.

### Do not use when

- The accelerator's own venv and CLI tools need setting up — use `setup-local-env` instead.
- The datasets repo does not exist yet — use `bootstrap-datasets-repo` instead (its `populate` runs this skill's scaffold step).
- The infra repo does not exist yet — use `bootstrap-infra-repo` instead (its `populate` runs this skill's scaffold step).
- Terraform must actually change infrastructure — that goes through `open-terraform-pr` and CI, never a container.

## Inputs

### From the user

- **Which repo** — `datasets` or `infra`.
- **Workspace host / account ID** — only for the optional `make login`.
- **AWS profile** — infra only, for the optional `make login-aws` and `make plan`; the same name
  as `AWS_PROFILE` in `accelerator/.env`.

### From the repo

- `${CLAUDE_SKILL_DIR}/templates/datasets/` — `.devcontainer/{devcontainer.json,Dockerfile,install-tools.sh,databricks-login.sh}` and `Makefile`.
- `${CLAUDE_SKILL_DIR}/templates/repo/` — the infra repo's: the same two scripts, plus
  `aws-login.sh`, `aws-cli.asc` (the AWS CLI team's signing key), `Makefile` and the Checkov lock
  `requirements-dev.in` / `requirements-dev.txt`.
- `<datasets-repo>/tool-versions`, `<infra-repo>/tool-versions` — the tool pins (the accelerator's copy, drift-checked).
- `<datasets-repo>/requirements-dev.txt` — the hashed lock the image installs; nothing else is pip-installed.
- `<infra-repo>/.github/workflows/security-scan.yml` — `CHECKOV_VERSION` and `CRITICAL_CHECKS`, read by `make doctor` and `make scan`.
- The repo locations, through `scripts/lib/repos.sh`.

### From upstream skills

- `bootstrap-datasets-repo` — the datasets repo, with `tool-versions` and `requirements-dev.txt`.
- `bootstrap-infra-repo` — the infra repo, with `tool-versions`.

## Prerequisites

- [ ] The target repo is cloned and has `tool-versions`; datasets also `requirements-dev.txt`.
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

Run (offline, idempotent, never overwrites), with `datasets` or `infra`:

```
bash ${CLAUDE_SKILL_DIR}/scaffold.sh datasets
bash ${CLAUDE_SKILL_DIR}/scaffold.sh infra
```

It writes `.devcontainer/` and `Makefile` (infra: also the Checkov lock) into the repo and lists
each file as `created` or `kept`.

### Step 2: Build and verify the container

Run:

```
bash ${CLAUDE_SKILL_DIR}/scaffold.sh verify datasets
bash ${CLAUDE_SKILL_DIR}/scaffold.sh verify infra
```

It builds the image (first build: several minutes; later ones reuse the cache), recreates the
container (a running one for that repo is replaced, so the check always uses the current
templates), and runs `make doctor` (installed tools against `tool-versions`; infra also Checkov
against `security-scan.yml`) and `make check`. Datasets: compile, contract check, `pytest` with
`REQUIRE_SPARK=1`; it also fails on any skipped test. Infra: `terraform fmt -check`, `terraform
validate` without backend or credentials and with the lock file read-only, and Checkov's
blocking checks on the files a commit would contain. On failure, read the printed output, fix the template in this skill (not only the
copy in the repo), re-copy it, and re-run.

### Step 3: Offer the logins

Only if the user wants `make bundle-validate` / `make deploy-personal` (datasets) or `make plan`
(infra). Databricks: on the host, in the repo folder, `make login HOST=https://<workspace-host>`
or `make login ACCOUNT_ID=<account-id>`. It starts a short-lived container that alone publishes
host port 8020 while the CLI waits for the browser callback; the token lands in the shared
`dbx-dev-databricks` volume, so one login serves every repo's container and survives rebuilds.
AWS (infra): `devcontainer exec --workspace-folder <infra-repo> make login-aws AWS_PROFILE=<p>`
signs in by device code; the first time it asks for the IAM Identity Center settings. Then `make
plan AWS_PROFILE=<p>` plans read-only with `-lock=false`. The user completes every browser step;
never ask for a token or password.

### Step 4: Validate

Run the checks under Verification. If any fails, return to Step 2.

## Outputs

### Files changed

- `<datasets-repo>/.devcontainer/devcontainer.json`, `Dockerfile`, `install-tools.sh`, `databricks-login.sh` — new; committed through a pull request.
- `<datasets-repo>/Makefile` — new; committed through a pull request.
- `<infra-repo>/.devcontainer/` (the same plus `aws-login.sh`, `aws-cli.asc`), `Makefile`,
  `requirements-dev.in`, `requirements-dev.txt` — new; committed through a pull request.
- Local only: the built images and the `dbx-dev-databricks`, `dbx-dev-aws` and
  `dbx-dev-terraform` Docker volumes.

### Report to the user

- Files created or kept.
- `make doctor` lines and the `make check` result (datasets: `N passed`, nothing skipped; infra:
  fmt, validate and the Checkov gate passed).
- How to use it: VS Code "Reopen in Container", or `devcontainer up` / `devcontainer exec ... make check`.
- Which logins were done, and that the PR for the new files is the next step.

## Verification

- `devcontainer exec --workspace-folder <datasets-repo> make -s doctor` (or `<infra-repo>`) prints only `[OK]` lines.
- Datasets: `devcontainer exec --workspace-folder <datasets-repo> make -s check` reports `N passed` with no `skipped`.
- Infra: `devcontainer exec --workspace-folder <infra-repo> make -s check` exits 0, and `git
  status` in the infra repo shows no change to `.terraform.lock.hcl`.
- `python3 scripts/check_template_drift.py` reports no drift for `scaffold-devcontainer` files.
- After a login: `devcontainer exec --workspace-folder <datasets-repo> make bundle-validate`, or
  `make plan AWS_PROFILE=<p>` in the infra container, succeeds.

## Rules

### Always

- Change a template here first, then copy it to the repo; the drift check keeps them identical.
- Take tool versions only from `tool-versions` and Python packages only from a hashed `requirements-dev.txt`.
- Keep `install-tools.sh` and `databricks-login.sh` identical in `templates/datasets/` and
  `templates/repo/`; CI compares them.
- Keep the image Linux (Ubuntu 24.04, the GitHub runner OS) and buildable on arm64 and amd64.
- Keep the container offline by default: `make check` needs no credentials.

### Never

- Never publish the image to a registry or point CI at it.
- Never mount host credential files (`~/.databrickscfg`, `~/.aws`) into the container; log in inside it.
- Never deploy to `dev` or `prod` from the container; only CI does (`personal` is the local target).
- Never add a local `terraform apply` or a plan that takes the state lock; `make plan` stays `-lock=false`.
- Never publish a port from a dev container; only the short-lived login container borrows 8020.

## Known issues

- `devcontainer exec --workspace-folder <datasets-repo> make login HOST=https://<workspace-host>`
  (the first version's way) now refuses: containers publish no port, so run `make login` on the host.
- Two `make login` runs at once collide on host port 8020; run them one after the other.
- The AWS CLI team's key in `aws-cli.asc` expires 2027-07-01. When AWS publishes its renewal,
  replace the file (the fingerprint the install checks stays the same) or the image build fails.
- Docker Desktop needs a paid licence above certain company sizes; Colima avoids that.

## References

- `${CLAUDE_SKILL_DIR}/scaffold.sh` — execute: `datasets` / `infra` write the files, `verify datasets` / `verify infra` build and check.
- `${CLAUDE_SKILL_DIR}/templates/datasets/` — read: the files written into the datasets repo.
- `${CLAUDE_SKILL_DIR}/templates/repo/` — read: the files written into the infra repo.
- [`docs/auth-standard.md`](../../../docs/auth-standard.md) — read: how logins inside a dev container fit the auth standard.
