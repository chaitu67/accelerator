# terraform-setup skills

The skills in this phase set up the Terraform *project* inside the sibling
`databricks` repo (cloned via [clone-sibling-repos](../../../.claude/skills/clone-sibling-repos/SKILL.md)) and
confirm the environment can actually run it. This is distinct from `clone-sibling-repos`/`setup-local-env`, which manage the
`accelerator` repo's own tooling and local environment.

This group deliberately stops at "the project exists and I can run terraform against it" — it
does **not** include creating any real Databricks/AWS infrastructure. That's
[platform-deployment](platform-deployment.md), run
after [github-cicd](github-cicd.md) — see that group's README for why the order
is scaffold → CI/CD → first real deployment, not scaffold → deployment → CI/CD.

## Skills in this phase

- `scaffold-infrastructure` — creates the `infrastructure/` Terraform project inside
  `databricks/` (or reuses it if it already exists).
- `check-prerequisites` — read-only audit of everything needed to actually run
  `terraform init/plan/apply` (repo, scaffold, CLI tools, AWS/Databricks authentication). If
  the AWS or Databricks check fails, drills into its matching sub-skill:
  - `authenticate-aws` — gets `aws sts get-caller-identity` passing.
  - `authenticate-databricks` — gets `databricks current-user me` passing.

## Convention

- A new skill follows [`docs/skill-standard.md`](../../skill-standard.md): its own folder
  `.claude/skills/<name>/` (flat, no numbers) with `metadata.layer: foundation`. Its
  place in this phase is set by `metadata.requires`, and it shows up in `registry/skills.yaml`.
- Skills that create real, billed Databricks/AWS infrastructure belong in
  `platform-deployment`, not here — this group is scaffold-and-audit only.
