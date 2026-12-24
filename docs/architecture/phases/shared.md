# shared skills

Skills in this group are **generic and repo-agnostic** — unlike `clone-sibling-repos`–`platform-deployment`, they have no
dependency on that sequence (cloning the sibling repo, local tooling, Terraform scaffolding,
CI/CD setup, or a deployed workspace) and aren't specific to Databricks/Terraform content.
Numbered `shared` (before `clone-sibling-repos`) precisely to signal that: nothing here waits on anything else in
this project, and everything here could run standalone from the very first day of a repo's
life, or be dropped into a completely different project unchanged.

## Skills in this phase

- `scaffold-pr-security-scan` — scaffolds a GitHub Actions workflow that runs a security scan
  (secrets, IaC misconfiguration, dependency vulnerabilities) on every pull request, in any repo,
  regardless of what changed. Posts results as a PR comment; fails the check only on
  CRITICAL/HIGH severity findings.
- `audit-repo-security` — runs an on-demand or scheduled deep security audit of a whole target
  repo (GitHub platform settings, secrets, IaC, Actions hygiene, cloud hardening where
  applicable) and scores it 0-100 against a fixed severity-weighted rubric. Complements `scaffold-pr-security-scan`
  (which only covers CI-gated PR diffs) rather than replacing it. Every run is saved as a new
  dated exemplar in `audit-repo-security/exemplars/`, which also doubles as the style guide for
  writing the next report.

## Convention

- A new skill follows [`docs/skill-standard.md`](../../skill-standard.md): its own folder
  `.claude/skills/<name>/` (flat, no numbers) with `metadata.layer: governance`. Its
  place in this phase is set by `metadata.requires`, and it shows up in `registry/skills.yaml`.
- Before adding something here, double-check it really has no dependency on the foundation or
  platform skills and isn't Databricks/Terraform-specific — if it needs the sibling repo cloned,
  local tooling installed, or a deployed workspace, it belongs in another layer, not here.
