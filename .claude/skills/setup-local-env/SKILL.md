---
name: setup-local-env
description: Sets up or refreshes the accelerator project's local dev environment, a project-scoped Python venv plus the Terraform, AWS, Databricks, and GitHub command-line tools. Use when the user asks to set up, install, or refresh the local environment or toolchain, or before running Python/terraform/aws/databricks/gh commands in this project. Not for cloning sibling repos (use clone-sibling-repos).
metadata:
  layer: foundation
  kind: bootstrap
  risk: writes-code
  requires: []
---

# Set up the local environment

## Goal

One idempotent local environment for the accelerator repo: a Python venv at
`<accelerator repo root>/.venv`, on the Python version pinned in `<accelerator>/tool-versions`,
with the exact packages of the hashed lock `requirements.txt`, plus the CLI tools this project's
workflows depend on, installed via Homebrew only if missing. It ends with a report comparing each
tool with its pin (the versions CI uses). It never installs Homebrew itself, never recreates an
existing venv unless asked, and never touches unrelated Homebrew formulas.

## When to use

### Use when

- The user asks to set up, install, or refresh the local environment/toolchain for accelerator.
- Before running Python/terraform/aws/databricks/gh commands in this project.
- After `requirements.txt`, `tool-versions`, or the tool list in `setup.sh` changes (re-run to sync).

### Do not use when

- The user wants the sibling repos checked out — use `clone-sibling-repos` instead.
- The user wants cloud credentials configured — use `manage-auth` instead.

## Inputs

### From the user

- None.

### From the repo

- `${CLAUDE_SKILL_DIR}/requirements.in` — the direct pip packages (edit this one).
- `${CLAUDE_SKILL_DIR}/requirements.txt` — the hashed lock compiled from it; pip installs exactly this.
- `<accelerator>/tool-versions` — pinned Python, Terraform, Databricks CLI and Java versions,
  read through `scripts/lib/versions.sh`.
- `${CLAUDE_SKILL_DIR}/setup.sh` — the CLI tool list (`ensure_brew_tool` lines).
- The accelerator repo root, which the script resolves itself via `git rev-parse --show-toplevel`,
  so it works regardless of the caller's cwd.

### From upstream skills

- None.

## Prerequisites

- [ ] Working directory is inside the accelerator git repo.
- [ ] `python3.12` (the `PYTHON_VERSION` pin) is on `PATH`, or Homebrew is, so the script can install `python@3.12`.
- [ ] Homebrew is installed for the CLI tool step (https://brew.sh); without it the venv is still set up and the script stops before the tools.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Run the setup script
- [ ] Step 2: Handle a missing Homebrew
- [ ] Step 3: Validate
- [ ] Step 4: Tell the user the one-time terminal checks
```

### Step 1: Run the setup script

Run exactly (idempotent — safe to re-run any time):

```
bash ${CLAUDE_SKILL_DIR}/setup.sh
```

It manages:

- **Python venv** at `<accelerator repo root>/.venv` on the pinned Python, packages from the
  hashed lock `requirements.txt` (`pip install --require-hashes`). An existing `.venv` on the
  pinned Python is reused and synced. One on another Python makes the script stop and print the
  re-run command with `--recreate-venv`; ask the user before running it (the venv holds only
  lock packages, so rebuilding loses nothing).
- **Pinned versions:** a final `[OK]` / `[DRIFT]` / `[MISSING]` line per tool against
  `tool-versions`. Homebrew cannot pin an arbitrary release, so drift is reported with the
  upgrade command, not fixed.
- **CLI tools** via Homebrew: `terraform`, `aws` (awscli), `databricks`, `gh` (GitHub CLI). Installed
  only if missing; existing installs are left alone.

### Step 2: Handle a missing Homebrew

If Homebrew isn't installed, the script sets up the Python venv fully, then stops and tells the user
to install Homebrew manually (https://brew.sh) rather than running the Homebrew installer itself —
that installer needs sudo and touches the system outside this project, which isn't a step to take
unprompted. Relay that to the user. Re-running the skill after Homebrew is installed picks up the
CLI tools.

### Step 3: Validate

Run the checks under Verification. If a package or tool is missing, fix the cause (edit
`requirements.txt` or the tool list) and re-run Step 1. Proceed only when they pass.

### Step 4: Tell the user the one-time terminal checks

These don't happen inside the skill's Bash calls (which run in an isolated shell), so after the
skill reports success, tell the user to check for them in their actual terminal:

- **`brew`/`terraform`/`aws`/`databricks` show "command not found" even though the skill just
  installed them:** a fresh Homebrew install doesn't add itself to `PATH` for future shells on its
  own — it needs `eval "$(/opt/homebrew/bin/brew shellenv)"` in `~/.zprofile` (Apple Silicon path
  shown; Intel Macs use `/usr/local/bin/brew`). Have the user add that line if it's missing, then
  open a new terminal (a plain `source ~/.zprofile` in the current one also works).
- **Plain `python` doesn't work:** macOS ships no `python` command, only `python3` — this is
  normal, not a broken install. The venv only provides a `python` alias while activated
  (`source .venv/bin/activate`); otherwise use `python3` or the absolute-path binaries below.

#### Growing it

- **New pip package:** add a line to `requirements.in`, regenerate the lock with
  `pip-compile --generate-hashes --strip-extras --no-emit-index-url -o requirements.txt requirements.in`
  (pip-tools, run under the pinned Python), then re-run `setup.sh`.
- **Tool version bump:** change `<accelerator>/tool-versions` and the copies in the infra and
  standard-datasets repos together (`scripts/check_template_drift.py` checks them).
- **New CLI tool:** add an `ensure_brew_tool <binary> <brew-formula> [tap]` line in `setup.sh`
  next to the existing ones, then re-run it.

## Outputs

### Files changed

- `<accelerator repo root>/.venv` — created if missing (rebuilt only with `--recreate-venv`), packages synced; gitignored, local only.
- Homebrew formula `python@3.12` — installed only if `python3.12` was missing.
- Homebrew formulas `terraform`, `awscli`, `databricks`, `gh` — installed system-wide only if their binaries were missing.

### Report to the user

- Python version and installed packages (the script prints `pip list --format=freeze`).
- The pinned-versions report, with any drift and its fix.
- Each CLI tool: already installed (with path) or newly installed.
- If Homebrew was missing: that the venv is ready and they must install Homebrew from https://brew.sh, then re-run.
- The one-time terminal checks from Step 4.

## Verification

- `<repo_root>/.venv/bin/python --version` prints the pinned `PYTHON_VERSION`.
- `<repo_root>/.venv/bin/pip list --format=freeze` lists every package in `requirements.txt`.
- `command -v terraform aws databricks gh` prints a path for each (when Homebrew is installed).

## Rules

### Always

- Invoke the venv's binaries by absolute path — `<repo_root>/.venv/bin/python`,
  `<repo_root>/.venv/bin/pip` — because Bash tool calls don't persist shell state (like an
  activated venv) between invocations; don't rely on `source .venv/bin/activate` carrying over.
- Call the Homebrew-installed CLI tools (`terraform`, `aws`, `databricks`) from the normal system
  `PATH`; they don't need the absolute-path treatment.

### Never

- Never install Homebrew itself — only tell the user to.
- Never delete or recreate an existing `.venv` without the user's go-ahead; `--recreate-venv` is the only path, and only for a venv on the wrong Python.
- Never `pip install` a package that is not in the lock; add it to `requirements.in` and recompile.
- Never run `brew` operations beyond installing the specific formulas listed (no `brew upgrade --all`, no touching unrelated casks/formulas).

## Known issues

- A fresh Homebrew install is not on `PATH` for new shells, and macOS has no plain `python`; both
  are covered in Step 4 and are not broken installs.

## References

- `${CLAUDE_SKILL_DIR}/setup.sh` — execute: idempotent venv + Homebrew CLI tool setup.
- `${CLAUDE_SKILL_DIR}/requirements.in` — read (edit to add packages): direct pip packages.
- `${CLAUDE_SKILL_DIR}/requirements.txt` — read: the hashed lock, generated from `requirements.in`.
- `../../../tool-versions` — read: the pinned tool versions shared with the infra and datasets repos.
