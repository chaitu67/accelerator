# accelerator

Skills and agents that automate a Databricks/Terraform platform. Infrastructure lives in the
**infra repo**: a sibling checkout set by `INFRA_REPO_URL` / `INFRA_REPO_DIR` in `.env` (default:
the first entry of `clone-sibling-repos/repos.txt`). Scripts find it only through
`scripts/lib/infra.sh`; docs write its paths as `<infra-repo>/...`. Standard datasets (ODCS
contracts deployed with an Asset Bundle) live in a separate **standard-datasets repo**, resolved
by `scripts/lib/repos.sh`, and follow [`docs/dataset-standard.md`](docs/dataset-standard.md).
See `README.md`.

## Skill standard (binding)

Every skill created or edited in this repo follows [`docs/skill-standard.md`](docs/skill-standard.md):

- Use the `author-accelerator-skill` skill (`.claude/skills/author-accelerator-skill/`) for any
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
- Names follow `docs/naming-conventions.md` (this repo; the infra repo carries a copy that
  `scripts/check_template_drift.py` keeps identical).
- Examples stay generic; both repos are public. Nothing may assume a particular infra repo name
  or account: `lint_skills.py` fails a script that hardcodes the infra repo location.
