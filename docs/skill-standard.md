# Accelerator skill standard

Every `SKILL.md` in this repo follows this standard. The tools, scripts and steps differ per
skill; the frontmatter fields and the header/subheader skeleton do not. A skill delivers one goal
under defined rules, so every skill reads the same way: goal, when, inputs, preconditions, steps,
outputs, proof, rules.

- Start every new skill from [`templates/skill/SKILL.md`](../templates/skill/SKILL.md).
- Check it with `python3 scripts/lint_skills.py <path-to-SKILL.md>` before opening a PR.
- The `author-accelerator-skill` skill (`.claude/skills/author-accelerator-skill/`) walks
  through both.

Built on Anthropic's published guidance (platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices,
code.claude.com/docs/en/skills). Where this standard is stricter, it says why.

## Contents

1. Frontmatter
2. Section skeleton
3. Writing rules
4. Accelerator-specific rules
5. Review checklist
6. Enforcement and exceptions

## 1. Frontmatter

```yaml
---
name: create-catalog
description: Creates Unity Catalog catalogs with schemas and external S3 storage. Use when the user asks to create a catalog, schema, or external location. Not for volumes (use create-volume).
metadata:
  layer: platform
  kind: capability
  risk: writes-infra
  requires: [setup-cicd, create-workspace]
---
```

| Field | Rule | Source |
|---|---|---|
| `name` | Required. Lowercase letters, numbers, hyphens only (`^[a-z0-9]+(-[a-z0-9]+)*$`), max 64 chars, no `anthropic`/`claude`. **No numbers-as-ordering** (`5-2-…`): order lives in `metadata`/the registry, not the identity. Prefer `verb-object` (`create-catalog`) or gerund (`creating-catalogs`). | Anthropic spec; numbering rule is ours |
| `description` | Required. Third person. Max 1024 chars; **aim under 400** — every skill's description is loaded every session. Must say what it does **and** contain `Use when`. Name the nearest neighbor it is *not* for. No implementation detail (module names, tfvars files) — that belongs in the body. | Anthropic spec; 400 and `Use when` are ours |
| `metadata.layer` | Required. `foundation` \| `platform` \| `organization` \| `data` \| `governance` | Ours |
| `metadata.kind` | Required. `bootstrap` \| `capability` \| `workflow` \| `router` \| `cross-cutting` | Ours |
| `metadata.risk` | Required. Highest risk the skill can cause: `read-only` \| `writes-docs` \| `writes-code` \| `writes-infra` \| `destructive` — `writes-infra` = creates or changes real cloud resources, billed or not (buckets, IAM roles, workspaces); `destructive` = can delete them | Ours |
| `metadata.requires` | Required, may be `[]`. Inline list of skill `name`s that must have run first. | Ours |
| `allowed-tools` | Optional. Pre-approve the skill's own scripts, e.g. `Bash("${CLAUDE_SKILL_DIR}/deploy.sh" *)`. Never pre-approve `terraform apply`. | Claude Code |
| Other Claude Code fields | Optional (`argument-hint`, `disable-model-invocation`, `context: fork`, …). Use only with a stated reason. | Claude Code |

`metadata` is accepted and ignored by Claude Code and is portable to claude.ai and the Skills
API. `scripts/gen_registry.py` builds `registry/skills.yaml` and the README index from these
fields, so there is no second source of truth.

**Location.** A skill lives at `.claude/skills/<name>/SKILL.md`: one level deep, folder equal to
`name`. Claude Code does not discover skills nested deeper. Grouping into phases is
`metadata.layer`, not folders.
Write `requires` as an inline list (`[a, b]`) so the linter can parse it.

## 2. Section skeleton

Every skill has exactly these H2 sections, in this order, with these exact H3s. A section that
does not apply still appears and contains `None.` — identical structure is the point.

| # | H2 | Fixed H3s | What goes in it |
|---|---|---|---|
| — | `# <Title>` | — | Exactly one H1, sentence case. |
| 1 | `## Goal` | — | 1–2 sentences: outcome + scope boundary (what it deliberately does not do). |
| 2 | `## When to use` | `### Use when`, `### Do not use when` | Triggers; neighbors and which skill to use instead. |
| 3 | `## Inputs` | `### From the user`, `### From the repo`, `### From upstream skills` | The skill's input contract. Each user input says why it is needed and its suggested default. |
| 4 | `## Prerequisites` | — | `- [ ]` checklist of state that must be true before Step 1, each naming what establishes it. |
| 5 | `## Workflow` | `### Step N: <Verb phrase>` (N = 1, 2, 3 … in order) | The only variable part. Starts with a copyable checklist of the steps. Tools, scripts, `AskUserQuestion`, agents are called here. H4 allowed only here. |
| 6 | `## Outputs` | `### Files changed`, `### Report to the user` | The output contract: what lands on disk, and what the final message must contain. |
| 7 | `## Verification` | — | How to prove the outcome exists (query, CLI read-back), not just that a command exited 0. |
| 8 | `## Rules` | `### Always`, `### Never` | Guardrails. Short imperative bullets. |
| 9 | `## Known issues` | — | Gotchas and recovery. When a gotcha applies to more than one skill, keep it in one shared doc under `docs/` and link it rather than copying. |
| 10 | `## References` | — | Every bundled script/file and shared doc, each with *what it is* and *execute vs read*. |

Mapping from today's headings: `Before starting` → Prerequisites; `Phase N` → `Step N`;
`Constraints` → Rules; `Key difference…`/`Known gap…` → Goal (scope) or Known issues;
`Adding #2 and beyond` → a Workflow step or a Known issues note.

## 3. Writing rules (Anthropic best practice)

- **Concise.** Claude is already capable; add only what it would not know — this project's
  conventions, gotchas, and decisions. Every line is a recurring token cost.
- **Body under 500 lines** (hard limit, linted). Under ~200 is the target. Move detail to
  reference files.
- **Progressive disclosure, one level deep.** SKILL.md links to reference files; reference files
  do not link onward to more reference files. Reference files over 100 lines start with a table of
  contents. Name them descriptively (`iam-trust-policy.md`, not `notes2.md`).
- **Match freedom to fragility.** Exact commands ("run exactly this, add no flags") for
  infra-changing steps; heuristics for judgment steps (which pattern fits).
- **Feedback loops.** Any step that changes code or infra ends in validate → fix → repeat; never
  proceed on a failed validation.
- **Scripts solve, don't defer.** Handle expected errors with a clear message naming the fix (the
  skill to run). No unexplained constants — comment why `30s`. List required tools/packages.
- **Say execute vs read.** "Run `deploy.sh plan`" vs "See `implement.sh` for the module shape".
- **One default, one escape hatch.** Don't offer five options.
- **Consistent terms.** Use the same word for the same thing across all skills (`workspace`,
  `catalog`, `unit`, `tier`, `pattern`) — see `<infra-repo>/docs/naming-conventions.md`.
- **No time-sensitive text.** No "as of last week" / "currently in beta". Dated decisions go in
  `docs/`, not the skill.
- **Forward slashes, repo-relative paths, `${CLAUDE_SKILL_DIR}`** for bundled scripts.
- **MCP tools by full name** (`Server:tool_name`).
- **Evaluate before trusting.** At least three realistic test prompts (should-trigger,
  should-not-trigger, edge case) run before merge; record them in the PR. Check that a smaller
  model (Haiku/Sonnet) can follow it, since the agents here run on Sonnet.

## 4. Accelerator-specific rules

These go in the relevant skill's `### Always` / `### Never` whenever its `risk` is `writes-infra` or
`destructive`:

- Terraform reaches real infra only through a PR and CI. Show the plan; never apply without
  explicit approval; never `terraform destroy` unless the request says so in those words.
- Never guess account IDs, regions, workspace targets, or the active AWS/Databricks identity —
  confirm.
- Names follow `<infra-repo>/docs/naming-conventions.md`; link it, don't restate it.
- One resource type per PR.
- Generic examples only (`sales`, `finance`, `analytics`) — the repos are public.
- A new instance of an existing resource type is a committed `*.auto.tfvars` edit, never a CI
  workflow or repo-variable change.
- Terraform a skill scaffolds lives as real files in `<skill>/templates/` (`infrastructure/<path>`
  for whole files, `append/<file>.<name>.tf` for appended blocks), never as heredocs in a script.
  `scripts/check_template_drift.py` (CI, weekly too) fails when they differ from the live repo
  beyond comments and descriptions.

## 5. Review checklist

```
- [ ] Started from templates/skill/SKILL.md
- [ ] lint_skills.py passes
- [ ] gen_registry.py run; registry/skills.yaml and README committed
- [ ] name: verb-object, kebab, no ordering numbers
- [ ] description: third person, what + "Use when" + not-for, under 400 chars, no implementation detail
- [ ] metadata layer/kind/risk/requires set honestly (risk = worst case)
- [ ] Goal states the scope boundary
- [ ] Do not use when names the neighbor skill
- [ ] Every user input has a reason and a default
- [ ] Workflow has a checklist and ends in a validation step
- [ ] Verification reads back real state
- [ ] writes-infra/destructive skills carry the section 4 rules
- [ ] Shared gotchas linked, not copied
- [ ] Every script in References says execute or read
- [ ] Scripts that call aws/databricks/gh source scripts/lib/auth.sh; no credential files, hardcoded
      profiles or login commands (docs/auth-standard.md; enforced by lint_skills.py)
- [ ] 3+ test prompts run and recorded in the PR
```

## 6. Enforcement and exceptions

- `scripts/lint_skills.py` checks frontmatter, the exact section skeleton, step numbering, body
  length, that relative links resolve, that the folder equals `name` one level under
  `.claude/skills/`, and that every `requires` entry is a real skill. Run it with no arguments
  to check the whole repo.
- `scripts/gen_registry.py --check` fails when `registry/skills.yaml` or the README index is
  stale.
- CI (`.github/workflows/skills.yml`) runs both, plus `shellcheck` on skill scripts, on every PR
  that touches skills, templates, scripts or the standard.
- `CLAUDE.md` at the repo root makes this standard binding for every session and agent.
- A PostToolUse hook (`.claude/settings.json` → `scripts/hooks/lint-skill-on-edit.sh`) runs the
  linter on every `SKILL.md` that Claude writes or edits and feeds any failure straight back.
- When rewriting an existing skill, `scripts/check_preservation.py <SKILL.md>` lists every
  command, path and identifier from the previous version (git `HEAD`) that the new one lost.
- Changing the skeleton means changing this doc, the template, and the linter in the same PR.
