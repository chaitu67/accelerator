# accelerator

Skills and agents that automate a Databricks/Terraform platform. Infrastructure lives in the
sibling `databricks` repo; see `README.md`.

## Skill standard (binding)

Every skill created or edited in this repo follows [`docs/skill-standard.md`](docs/skill-standard.md):

- Use the `author-accelerator-skill` skill (`.claude/skills/00-shared/0.3-author-skill/`) for any
  skill creation or edit, including when asked through another tool or agent.
- Start from [`templates/skill/SKILL.md`](templates/skill/SKILL.md). Keep its exact H2/H3
  skeleton; only `### Step N:` headings vary.
- Frontmatter: kebab `name` with no number, third-person `description` containing "Use when",
  and `metadata` with `layer`, `kind`, `risk`, `requires`.
- A skill is not done until `python3 scripts/lint_skills.py <path>` prints PASS.
- Rewriting an existing skill: `python3 scripts/check_preservation.py <path>` must print KEPT.
- Changing the skeleton means changing the standard, the template, and the linter together.

## Working rules

- Terraform reaches real infrastructure only through a PR and CI; never apply locally.
- Names follow `databricks/docs/naming-conventions.md`.
- Examples stay generic; both repos are public.
