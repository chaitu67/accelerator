---
name: author-accelerator-skill
description: Creates or revises a skill in the accelerator repo so it follows the accelerator skill standard (fixed frontmatter, fixed header skeleton, lint-clean). Use when the user asks to create, add, write, scaffold, restructure, or update a skill or SKILL.md in this repo. Not for running an existing skill.
metadata:
  layer: governance
  kind: cross-cutting
  risk: writes-code
  requires: []
---

# Author an accelerator skill

## Goal

Produce a new or revised `SKILL.md` that matches `docs/skill-standard.md` exactly and passes
`scripts/lint_skills.py`. It writes the skill files; it does not run the skill being authored or
deploy anything.

## When to use

### Use when

- The user asks to create, add, scaffold, or write a new skill in this repo.
- An existing skill is being edited (any edit brings it up to the standard).
- A skill needs restructuring or migrating to the standard.

### Do not use when

- The user wants to run a skill — invoke that skill directly.
- The change is to an agent definition in `.claude/agents/` — agents are not covered by this standard.

## Inputs

### From the user

- **Goal** — the one outcome the skill delivers; needed for `## Goal` and the description.
- **Triggers** — phrases a user would say; needed for `description` and `### Use when`.
- **Neighbors** — the closest existing skill it must not overlap; needed for `### Do not use when`.
- **Risk** — worst thing it can cause; suggest a default from what it touches.

### From the repo

- `docs/skill-standard.md` — the binding standard.
- `templates/skill/SKILL.md` — the starting skeleton.
- Existing `SKILL.md` files in the target group — to pick the folder and avoid overlapping triggers.

### From upstream skills

- None.

## Prerequisites

- [ ] Working directory is inside the `accelerator` repo.
- [ ] `python3` is available (the linter uses the standard library only).

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Settle goal, triggers, neighbors, risk
- [ ] Step 2: Place and scaffold the skill
- [ ] Step 3: Fill every section
- [ ] Step 4: Validate
- [ ] Step 5: Test the triggers
```

### Step 1: Settle goal, triggers, neighbors, risk

Read `docs/skill-standard.md`. Ask the user for any input above that is not already clear,
one `AskUserQuestion` at a time. If the goal covers more than one outcome, propose splitting it
into separate skills before writing anything.

### Step 2: Place and scaffold the skill

Choose the group folder by layer. Until the planned restructure, keep the existing numbered
folder convention (`<group>/<N.M>-<short-name>/`), but set the frontmatter `name` to
`verb-object` with no number. Copy the template:

```bash
mkdir -p .claude/skills/<group>/<N.M>-<short-name>
cp templates/skill/SKILL.md .claude/skills/<group>/<N.M>-<short-name>/SKILL.md
```

For an existing skill, keep its content but rearrange it into the template's sections, using the
heading map in section 2 of the standard.

### Step 3: Fill every section

Replace every `<placeholder>`. Keep every H2 and fixed H3 even when empty — write `None.`
Put tools, scripts and agent hand-offs inside `### Step N:` subsections only. Move detail over
roughly 200 lines into descriptively named reference files one level deep, and list them under
`## References` with "execute" or "read".

### Step 4: Validate

Run exactly:

```bash
python3 scripts/lint_skills.py <path-to-SKILL.md>
```

If it reports errors, fix them and run it again. Proceed only when it prints `PASS`. Treat
warnings as things to fix unless there is a stated reason not to.

### Step 5: Test the triggers

Write at least three prompts: one that should trigger the skill, one nearby that should not,
and one edge case. Check each against this skill's description and its neighbors' descriptions.
Record them for the PR body.

## Outputs

### Files changed

- `.claude/skills/<group>/<folder>/SKILL.md` — new or restructured, committed.
- Any reference files or scripts placed next to it, committed.

### Report to the user

- The skill's path, `name`, and description.
- Linter result (`PASS`, plus any accepted warnings with the reason).
- The three trigger-test prompts and their expected routing.
- Any overlap with an existing skill that was found and how it was resolved.

## Verification

- `python3 scripts/lint_skills.py <path>` prints `PASS`.
- `grep -c '<' <path>` finds no leftover template placeholders outside code blocks.

## Rules

### Always

- Start from `templates/skill/SKILL.md`; never write the skeleton from memory.
- Keep the exact H2 and H3 skeleton, in order, including `None.` sections.
- Write the description in third person, with "Use when" and a "Not for" neighbor.
- Set `metadata.risk` to the worst case, not the usual case.
- Link to `databricks/docs/naming-conventions.md` and shared docs rather than restating them.

### Never

- Never add a custom H2 or H3 outside `### Step N:`; put that content into the right standard section.
- Never put a number in the frontmatter `name`.
- Never commit a skill that fails the linter.
- Never use a real company's name or org chart in examples — the repos are public.

## Known issues

- Skills written before the standard fail the linter until migrated; that is expected and not a
  reason to bend a new skill.
- Claude Code also lets a skill be invoked by its folder name, so the numbered folders keep
  working alongside the unnumbered `name`.

## References

- [`docs/skill-standard.md`](../../../../docs/skill-standard.md) — read: the binding standard and review checklist.
- [`templates/skill/SKILL.md`](../../../../templates/skill/SKILL.md) — copy: the skeleton.
- [`scripts/lint_skills.py`](../../../../scripts/lint_skills.py) — execute: the structure and frontmatter check.
