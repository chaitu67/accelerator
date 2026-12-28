---
name: clone-sibling-repos
description: Clones the accelerator's tracked sibling git repositories, or one repo the user names, into the accelerator repo's parent folder so each sits next to it rather than inside it. Use when the user asks to pull down, clone, sync, or fetch the sibling repos to work against. Not for installing local tools or the Python environment (use setup-local-env).
metadata:
  layer: foundation
  kind: bootstrap
  risk: writes-code
  requires: []
---

# Clone sibling repos

## Goal

Each tracked repository is checked out as a sibling directory of `accelerator/` (same parent
folder), not nested inside it. It only adds new sibling directories; it never deletes, overwrites,
or resets anything that already exists there.

## When to use

### Use when

- The user asks to clone, sync, set up, pull down, or fetch the sibling repos for accelerator.
- The user names a specific repo (URL, `org/repo`, or plain name) to clone next to accelerator.

### Do not use when

- The user wants the local Python venv or CLI toolchain — use `setup-local-env` instead.
- The user wants to update a repo that is not a sibling of accelerator — run git directly.
- The user has no infra repo yet and needs one created — use `bootstrap-infra-repo` instead.

## Inputs

### From the user

- **Repo to clone** — optional. Default: none, which means process every entry in
  `${CLAUDE_SKILL_DIR}/repos.txt`. Do **not** ask for a repo link in that case — the list is the
  answer. If the user names one (URL, `org/repo`, or plain name), process that one instead.
- **Org/host for a bare repo name** — needed only when the user gives a name with no org/host;
  no default, ask. Don't guess.
- **Update existing checkouts?** — default no; only fetch an already-present checkout if the user
  asked to update it.

### From the repo

- `${CLAUDE_SKILL_DIR}/repos.txt` — the source of truth for which repos to clone by default: one git
  URL per line, blank lines and `#` comments ignored. The user maintains this list over time
  (adding/removing lines); always read it fresh rather than assuming a prior conversation's contents.
  Its first entry is the default infra repo.
- `INFRA_REPO_URL` / `INFRA_REPO_DIR` in `accelerator/.env` (non-secret; set with
  `manage-auth/auth.sh set`) — when `INFRA_REPO_URL` is set it is the infra repo and replaces the
  first entry of `repos.txt`; `INFRA_REPO_DIR` overrides where it is checked out. Read them only
  through `scripts/lib/infra.sh`, never by opening `.env`.
- The accelerator repo root, from `git rev-parse --show-toplevel`.

### From upstream skills

- None.

## Prerequisites

- [ ] Working directory is inside the accelerator git repo (so `git rev-parse --show-toplevel` resolves).
- [ ] `git` is installed and can reach the remote (credentials for private repos are the user's own).

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Choose the repos to process
- [ ] Step 2: Resolve the clone target directory
- [ ] Step 3: Resolve each clone URL
- [ ] Step 4: Check for an existing directory
- [ ] Step 5: Clone
- [ ] Step 6: Validate and report
```

Run Steps 3–5 for each repo to process.

### Step 1: Choose the repos to process

- No repo named: read `${CLAUDE_SKILL_DIR}/repos.txt` and process every entry. Then ask the infra
  library which infra repo is configured:

  ```bash
  bash -c '. scripts/lib/infra.sh; printf "url=%s\ndir=%s\n" "${INFRA_REPO_URL:-}" "$INFRA_REPO"'
  ```

  If `url` is non-empty, it replaces the first entry of `repos.txt` for this run (do not edit the
  file), and the infra repo's target directory is `dir` instead of the one derived in Step 4.
- A repo named: process that one. If it's a new addition the user wants kept around, append it to
  `${CLAUDE_SKILL_DIR}/repos.txt` as a full URL, deduped, so future runs pick it up automatically.

### Step 2: Resolve the clone target directory

Run `git rev-parse --show-toplevel` from inside this repo to get the accelerator repo root. The
clone target directory is the parent of that root. For example, if accelerator is at
`/workspace/databricks-workshop/accelerator`, clones land in `/workspace/databricks-workshop/`.

### Step 3: Resolve each clone URL

- A full git URL (https or ssh) — use as-is.
- An `org/repo` shorthand — assume GitHub: `https://github.com/org/repo.git`.
- A bare repo name with no org/host — ask the user which org/host it lives under. Don't guess.

### Step 4: Check for an existing directory

Derive the target directory name from the repo name (strip a trailing `.git`). Check whether
`<parent>/<repo-name>` already exists:

- Already a git checkout of the same remote: skip cloning and tell the user it's already present.
  "Same remote" compares host, owner and repo, case-insensitively, ignoring the scheme and a
  trailing `.git`: `https://github.com/acme/data.git` and `git@github.com:acme/data` match.
  Only run `git -C <dir> fetch` if they asked to update it.
- Exists but isn't a matching checkout: stop and ask before doing anything — never delete or
  overwrite an existing sibling directory.

### Step 5: Clone

Run exactly:

```bash
git clone <resolved-url> <parent-dir>/<repo-name>
```

### Step 6: Validate and report

Confirm each cloned directory with the checks under Verification. If a clone failed, report the
git error and the repo; do not retry by deleting anything. When processing the full list,
summarize all results at the end rather than reporting after each one.

## Outputs

### Files changed

- `<parent-dir>/<repo-name>/` — a new sibling checkout per cloned repo (outside the accelerator repo).
- `${CLAUDE_SKILL_DIR}/repos.txt` — only when the user asked to keep a newly named repo; one full URL appended, deduped.

### Report to the user

- The resulting path of each repo.
- For a full-list run, one summary: cloned / already present / skipped.
- Any directory that existed but wasn't a matching checkout, and that it was left untouched.

## Verification

- `git -C <parent-dir>/<repo-name> remote get-url origin` prints the resolved URL.
- `git -C <parent-dir>/<repo-name> rev-parse --show-toplevel` prints `<parent-dir>/<repo-name>`,
  not a path inside the accelerator repo.

## Rules

### Always

- Read `${CLAUDE_SKILL_DIR}/repos.txt` fresh on every run.
- Let `INFRA_REPO_URL` / `INFRA_REPO_DIR` from `.env` (via `scripts/lib/infra.sh`) win over the
  first entry of `repos.txt`.
- Clone into the parent of the accelerator repo root, never inside the accelerator repo.
- Ask for the org/host of a bare repo name.

### Never

- Never clone into an existing non-empty directory that isn't a matching git checkout.
- Never run destructive commands (rm, reset --hard, force-push) against the parent directory or its existing contents.
- Never ask for a repo link when no repo was named — use the list.
- Never open or print `accelerator/.env`.

## Known issues

- None.

## References

- `${CLAUDE_SKILL_DIR}/repos.txt` — read (and append to when asked): the default list of sibling repo URLs.
- `scripts/lib/infra.sh` — run: resolves the configured infra repo URL and checkout folder.
