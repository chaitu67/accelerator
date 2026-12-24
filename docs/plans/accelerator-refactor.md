# Plan: accelerator refactor — skill standard, then layered structure

Status: approved 2026-12-24. Steps 0-1: PR #1 (`refactor/skill-standard`). Step 2: branch `refactor/skill-layers`, stacked on PR #1.

## Goal

1. Every skill meets `docs/skill-standard.md` and passes `scripts/lint_skills.py`.
2. Skills are organized by layer (foundation, platform, organization, data, governance) with
   number-free names, a generated registry, and agents that route from the registry instead of
   hand-kept route tables.

Behavior does not change in either step: same scripts, same Terraform, same guardrails. Only
structure, names, and wording move.

## Baseline (2026-12-24)

- 30 skills; 1 passes the standard (`author-accelerator-skill`), 29 fail.
- Every name breaks the Anthropic name rule (dots, leading numbers).
- 93 numbered-name references in the agents and README; path references in 8 scripts and the
  group READMEs.
- The sibling `databricks` repo's docs reference skill names too (`naming-conventions.md`,
  `organization/patterns.md`, `01-pattern/**`).
- Uncommitted: `.claude/agents/infra-deployer.md`, `pr-dispatcher.md`, `docs/`, plus this
  session's standard, template, linter, `CLAUDE.md`, `0.3-author-skill`.
- The 10.x dataset-onboarding work described in `docs/plans/dataset-onboarding.md` is not on
  disk anywhere.

## Name and layer map

The single source for the renames. Folder = `.claude/skills/<name>/` after step 2 (see the step 2 decision).

| Today | New `name` | Layer | Kind | Risk |
|---|---|---|---|---|
| 0.1-pr-security-scan | scaffold-pr-security-scan | governance | cross-cutting | writes-code |
| 0.2-security-audit | audit-repo-security | governance | cross-cutting | writes-docs |
| 0.3-author-skill | author-accelerator-skill | governance | cross-cutting | writes-code |
| 01-clone-sibling-repo | clone-sibling-repos | foundation | bootstrap | writes-code |
| 02-setup-local-env | setup-local-env | foundation | bootstrap | writes-code |
| 3.1-scaffold-infrastructure | scaffold-infrastructure | foundation | bootstrap | writes-code |
| 3.2-check-prerequisites | check-prerequisites | foundation | bootstrap | read-only |
| 3.2.1-authenticate-aws | authenticate-aws | foundation | bootstrap | read-only |
| 3.2.2-authenticate-databricks | authenticate-databricks | foundation | bootstrap | read-only |
| 4.1-check-cicd-prerequisites | check-cicd-prerequisites | foundation | bootstrap | read-only |
| 4.2-setup-remote-backend | setup-remote-backend | foundation | bootstrap | writes-infra |
| 4.3-configure-github-oidc | configure-github-oidc | foundation | bootstrap | writes-infra |
| 4.4-create-workflows | create-cicd-workflows | foundation | bootstrap | writes-code |
| 4.5-open-terraform-pr | open-terraform-pr | foundation | cross-cutting | writes-code |
| 5.1-create-workspace | create-workspace | platform | capability | writes-infra |
| 5.2-create-unity-catalog | create-catalog | platform | capability | writes-infra |
| 5.3-manage-catalog-access | manage-catalog-access | platform | capability | writes-infra |
| 5.4-create-volume | create-volume | platform | capability | writes-infra |
| 6.0-manage-organization | manage-organization | organization | router | read-only |
| 6.1-discover-org-structure | discover-org-structure | organization | workflow | writes-docs |
| 6.2-map-databricks-pattern | map-org-pattern | organization | workflow | writes-docs |
| 6.2.1-build-pattern-module | build-pattern-module | organization | workflow | writes-code |
| 6.3-generate-deployment-plan | plan-org-deployment | organization | workflow | writes-docs |
| 6.4-deploy-organization | deploy-organization | organization | workflow | writes-infra |
| 7.1-discover-business-unit | discover-business-unit | organization | workflow | writes-docs |
| 7.2-deploy-business-unit | deploy-business-unit | organization | workflow | writes-infra |
| 8.1-discover-line-of-business | discover-line-of-business | organization | workflow | writes-docs |
| 8.2-deploy-line-of-business | deploy-line-of-business | organization | workflow | writes-infra |
| 9.1-discover-environment | discover-environment-tier | organization | workflow | writes-docs |
| 9.2-deploy-environment | deploy-environment-tier | organization | workflow | writes-infra |

`writes-infra` replaces `billed` in the standard: it covers real cloud changes whether billed
or not (IAM roles, OIDC providers). `destructive` stays reserved for teardown.

## Step 0 — baseline (one commit)

- Branch `refactor/skill-standard` in `accelerator`.
- Commit the uncommitted agents, `docs/`, and this session's standard work as the baseline.
- Standard tweak: `billed` → `writes-infra` (doc, template, linter).
- Add the PostToolUse hook (`.claude/settings.json`) that runs the linter on any edited
  `SKILL.md` and feeds failures back.
- Add `scripts/check_preservation.py`: for an old and a new SKILL.md, lists every command,
  script name, file path, and backticked identifier in the old one that is missing from the new
  one. This is the guard that the rewrite loses nothing.

## Step 1 — migrate all 29 skills to the standard, in place

Folders stay where they are. Each skill:

- Rearranged into the 10-section skeleton using the heading map in the standard
  (`Before starting` → Prerequisites, `Phase N` → `Step N`, `Constraints` → Rules, `Key
  difference`/`Known gap` → Goal or Known issues, `Adding #2+` → a Step or Known issues).
- Frontmatter: new `name`, description rewritten to <400 chars with "Use when" and a "Not for",
  `metadata` from the map above.
- Bundled scripts referenced as `${CLAUDE_SKILL_DIR}/<script>`, so step 2's folder moves don't
  touch skill bodies.
- Gotchas shared by several skills moved once into `docs/known-issues/` and linked:
  `iam-propagation.md`, `default-provider-target.md`, `two-phase-unit-rollout.md`,
  `pr-ci-only-apply.md`.
- Group README content that is real reasoning (why 05 runs after 04, why day-two groups are
  split out) moves to `docs/architecture/skill-layers.md`; the READMEs become thin indexes until
  step 2 deletes them.
- Same change, same commit: agents and `README.md` updated to the new names (93 references).

Execution: one subagent per group (00, 01–02, 03, 04, 05, 06, 07–09; 7 in parallel), each given
the standard, the map, and its skills; each must end with lint PASS and preservation check
clean. Then I review every diff before committing. One commit per group.

Done when: `lint_skills.py` 30/30 PASS, preservation check clean for all 29, agents route by
new names, a smoke test of 5 trigger prompts routes correctly.

## Step 2 — layered structure

**Decision during execution (2026-12-24): flat folders, not `<layer>/<name>/`.** Claude Code only
discovers `.claude/skills/<name>/SKILL.md`, one level deep; this session listed just the two
skills already at that depth, so 28 of 30 skills were never invocable by name. Layer folders
would have kept that bug. Skills are now `.claude/skills/<name>/`; the phase is `metadata.layer`,
shown grouped in `registry/skills.yaml` and the README index. The linter enforces folder == name
at depth one. Group READMEs moved to `docs/architecture/phases/` instead of being deleted, since
`skill-layers.md` only summarizes them.

Original plan text, for the record:


- Move to `.claude/skills/<layer>/<name>/` per the map; delete numbered group folders and
  READMEs. Flatten `3.2.1`/`3.2.2`/`6.2.1` out of their parents.
- Add `requires` lists to every skill's metadata (derived from today's "Before starting"
  sections), and `scripts/gen_registry.py` → `registry/skills.yaml` plus a generated skill index
  in `README.md`. Linter checks: every `requires` names a real skill; registry is up to date.
- Agents: replace hand-kept route tables with "read `registry/skills.yaml`" plus the routing
  judgment they keep (the two routing mistakes, the serverless gap, the hard rules). Path
  references in agents (`open-pr.sh`) updated.
- `databricks` repo: separate PR updating its docs' skill references to the new names, with the
  rename map in the PR body. Generated per-org docs (`deployment-plan.md` etc.) are updated too,
  since agents read them to decide what runs next.
- CI for `accelerator`: `.github/workflows/skills.yml` runs the linter, registry check, and
  `shellcheck` on PRs touching `.claude/` or `scripts/`.

Done when: same checks as step 1 plus registry check and CI green; `git grep` finds no numbered
skill name outside `docs/plans/` and the rename map.

## Deferred (separate plans)

- **DONE (refactor/terraform-templates):** Terraform heredocs → per-skill `templates/`, synced from
  the live repo, drift-checked in CI. (Placed per skill rather than in a shared
  `templates/terraform/`, so each skill stays self-contained.)
- `accelerator.config.yaml` and platform adapters — only once a second cloud or platform arrives.
- New skills (landing zone, service principal, schema, serverless workspace, 10.x data layer) —
  built on the new structure once it lands.

## Risks

| Risk | Mitigation |
|---|---|
| Rewrite drops a rule or gotcha | Preservation check per skill + human diff review |
| Renamed skills break agent routing | Agents updated in the same commit; trigger smoke test |
| Folder depth breaks discovery | Realized: nesting already broke discovery. Flat folders + linter location check |
| Cross-repo drift with `databricks` docs | Paired PR, merged together |
| Subagents rewrite inconsistently | Same brief + template + linter; I review all diffs |

## Findings from step 1 (fix later, not behavior changes in this refactor)

Recorded by the migration agents; none were changed in step 1.

- **FIXED (step 2 and fix/script-correctness): stale names in scripts.** User-facing messages and comments in bundled scripts still use old
  skill names (`init.sh`, `check.sh`, `authenticate.sh`, `scaffold.sh`, `scan.sh`, generated
  `variables.tf` descriptions). Fix in step 2 alongside the path moves.
- **FIXED (fix/skill-wording): check-prerequisites vs authenticate-aws profile resolution.** `check.sh` now uses the same order. `check.sh` check 4 uses the
  ambient AWS profile; `authenticate-aws` resolves `$AWS_PROFILE` → `aws_profile` in
  `terraform.tfvars` → `default`. They can disagree when tfvars names a non-default profile.
- **FIXED (fix/skill-wording): check-prerequisites tfvars.** Kept as `[WARN]` (every value has a default; CI never reads it); the skill now says so. A missing `terraform.tfvars` is only `[WARN]` in `check.sh`,
  though the skill historically called it required.
- **FIXED (fix/skill-wording): setup-local-env tool lists.** Some messages list Terraform/AWS/Databricks CLI but omit `gh`,
  which the script does install.
- **FIXED (fix/skill-wording): clone-sibling-repos remote match.** Defined: host/owner/repo, case-insensitive, scheme and `.git` ignored. "Same remote" is undefined for https vs ssh URL forms.
- **FIXED (fix/script-correctness). Bug: `setup-secrets.sh` region lookup** (configure-github-oidc). Under `set -euo pipefail`,
  line 40's `grep ... backend.tf | head | cut` has no `|| true`; a `backend.tf` without a
  `region =` line aborts the script before the `terraform.tfvars` / `us-east-1` fallbacks.
  `setup-oidc.sh` guards the same grep. One-line fix, own PR.
- **RESOLVED in step 1: check-cicd-prerequisites credential wording** was wrong in the old doc (client ID is a repo
  variable, not a secret; federated needs no secret). The new skill documents what `check.sh`
  does.
- **RESOLVED 2026-12-24: branch protection.** Both repos already had manual protection on `main`
  (PR + 1 approval, no force-push or deletion; `enforce_admins` off so the sole maintainer can
  merge). Added required status checks, pinned to the GitHub Actions app: accelerator `check` and
  `template-drift` (path filter removed so they run on every PR), databricks `scan`. Databricks
  `plan` is not required because it only runs for `infrastructure/**`. Still no skill sets this;
  add one only if the accelerator is used to bootstrap new repos.
- **FIXED (fix/script-correctness): logic conflict: discover-line-of-business vs deploy-line-of-business.** The discover skill
  refuses a tier whose tfvars entry still has `host = null`, but after a unit's workspace PR the
  host is always `null` until the first catalog PR, which is exactly what the deploy skill sets.
  Read literally, the first catalog for every unit is blocked. The intended check is probably
  "workspace merged, applied and `RUNNING`". Needs a decision and a wording fix.
- **FIXED (fix/skill-wording): deploy-business-unit DR entry** says "same as map-org-pattern Phase 2 would", but that skill
  writes docs, not tfvars; the tfvars analogue is in deploy-organization / build-pattern-module.
- **FIXED (fix/skill-wording): workspace display names.** Skills now use `<org>_<bu_key>_<env>`; DR standbys `<org>_<bu_key>_<env>_dr` (confirmed by the owner; added to naming-conventions.md). deploy-business-unit / deploy-environment-tier use
  `<bu_key>-<env>` display names (e.g. `flightops-dev`); the 01-pattern workspace naming standard
  is now `<org>_<bu>_<env>`. Check which is current.
- **RESOLVED 2026-12-24: example org names** are fictional (confirmed by the owner). Original: 07–09 keep the original examples `meridian-financial`, `flightops`,
  `crew_ops`; confirm none is a real company (repos are public).
- **FIXED (refactor/terraform-templates), partly wrong.** The manage-catalog-access half was
  incorrect: its scaffold already carries both prod `var.groups` validation blocks. The
  create-workspace `admin_emails` gap was real, as was a `terraform fmt` misalignment in the
  generated `catalogs.tf`. Original text: manage-catalog-access's `implement.sh` does not scaffold the
  prod `var.groups` naming `validation` blocks (live `variables.tf` has them; a fresh scaffold
  would not enforce prod group names). create-workspace's `implement.sh` has no `admin_emails`
  field, which the live repo and manage-catalog-access rely on. Fold into the heredoc →
  templates work.
- **FIXED (step 2): stale script messages in 05.** `deploy.sh`/`implement.sh` print "see SKILL.md Phase 1",
  "run 5.1-create-workspace's Phase 1 first", and old skill names; skills now have Steps.
- **FIXED (fix/skill-wording): CI host variable.** Workflows map the `DATABRICKS_HOST` repo variable to `TF_VAR_databricks_host`; create-catalog says so. Old create-catalog named both `TF_VAR_databricks_host` and the
  `DATABRICKS_HOST` repo variable; confirm which the workflows use.
- **Local apply tightened (deliberate).** Platform skills used to present local `deploy.sh apply`
  as an equal option; they now default to PR/CI, keep local `plan` for fast review, and allow
  local `apply` only on an explicit override, per the repo's never-apply-locally rule.
- **FIXED (fix/skill-wording): 00-shared README** (now docs/architecture/phases/shared.md) describes severity gating and dependency scanning that the Checkov switch
  removed (moot once the README is deleted in step 2).

## Findings from step 2

- **FIXED (fix/script-correctness): shellcheck warnings (14); CI now gates at warning level.** SC2337 (`grep -q` in a
  pipe under `pipefail` can report a false negative) in authenticate-aws `authenticate.sh` 49-50,
  check-cicd-prerequisites `check.sh` 42/123/131/133/135, configure-github-oidc
  `setup-databricks-federation.sh` 158. SC2164 (`cd` without `|| exit`) in the four platform
  `deploy.sh` files. SC2120 in authenticate-aws `aws_id`. Fix, then raise CI to `-S warning`.
- **check-prerequisites has `requires: []`** though its checks assume `setup-local-env` ran;
  decide whether that dependency is real.
- **Phase docs overlap the skills.** `docs/architecture/phases/` repeats per-skill detail that the
  migrated SKILL.md files now carry; consolidate into `skill-layers.md` in a later pass.

## Open questions

1. Where is the 10.x dataset-onboarding work? Treated as not built (default, unanswered).
2. PR per step: done that way (default, unanswered).
