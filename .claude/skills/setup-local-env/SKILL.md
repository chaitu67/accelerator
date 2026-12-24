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
`<accelerator repo root>/.venv` with the project's pip packages, plus the CLI tools this project's
workflows depend on, installed via Homebrew only if missing. It never installs Homebrew itself,
never recreates an existing venv, and never touches unrelated Homebrew formulas.

## When to use

### Use when

- The user asks to set up, install, or refresh the local environment/toolchain for accelerator.
- Before running Python/terraform/aws/databricks/gh commands in this project.
- After `requirements.txt` or the tool list in `setup.sh` changes (re-run to sync).

### Do not use when

- The user wants the sibling repos checked out — use `clone-sibling-repos` instead.
- The user wants cloud credentials configured — use `authenticate-aws` or `authenticate-databricks` instead.

## Inputs

### From the user

- None.

### From the repo

- `${CLAUDE_SKILL_DIR}/requirements.txt` — the pip packages to install into the venv.
- `${CLAUDE_SKILL_DIR}/setup.sh` — the CLI tool list (`ensure_brew_tool` lines).
- The accelerator repo root, which the script resolves itself via `git rev-parse --show-toplevel`,
  so it works regardless of the caller's cwd.

### From upstream skills

- None.

## Prerequisites

- [ ] Working directory is inside the accelerator git repo.
- [ ] `python3` is available (macOS ships `python3`, not `python`).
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

- **Python venv** at `<accelerator repo root>/.venv`, packages from `requirements.txt` in this skill's
  directory. An existing `.venv` is reused and synced, never deleted or recreated.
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

- **New pip package:** add a line to `requirements.txt`, then re-run `setup.sh`.
- **New CLI tool:** add an `ensure_brew_tool <binary> <brew-formula> [tap]` line in `setup.sh`
  next to the existing ones, then re-run it.

## Outputs

### Files changed

- `<accelerator repo root>/.venv` — created if missing, packages synced; gitignored, local only.
- Homebrew formulas `terraform`, `awscli`, `databricks`, `gh` — installed system-wide only if their binaries were missing.

### Report to the user

- Python version and installed packages (the script prints `pip list --format=freeze`).
- Each CLI tool: already installed (with path) or newly installed.
- If Homebrew was missing: that the venv is ready and they must install Homebrew from https://brew.sh, then re-run.
- The one-time terminal checks from Step 4.

## Verification

- `<repo_root>/.venv/bin/python --version` prints a Python version.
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
- Never delete or recreate an existing `.venv` — reuse it and sync packages into it.
- Never run `brew` operations beyond installing the specific formulas listed (no `brew upgrade --all`, no touching unrelated casks/formulas).

## Known issues

- A fresh Homebrew install is not on `PATH` for new shells, and macOS has no plain `python`; both
  are covered in Step 4 and are not broken installs.

## References

- `${CLAUDE_SKILL_DIR}/setup.sh` — execute: idempotent venv + Homebrew CLI tool setup.
- `${CLAUDE_SKILL_DIR}/requirements.txt` — read (edit to add packages): pip packages for the venv.
