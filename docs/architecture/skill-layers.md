# Skill layers and why they run in this order

The accelerator's skills fall into four layers. This doc keeps the reasoning that used to live in
the numbered group READMEs, so it survives the move to flat, layer-tagged skill folders. Skill names are the
number-free names from `docs/skill-rename-map.tsv`.

## Contents

1. Layers at a glance
2. Foundation: scaffold, then CI/CD, then the first real apply
3. Platform: one skill per resource type
4. Organization: whole-org pipeline and day-two skills
5. Rules that apply across a layer

## 1. Layers at a glance

| Layer | Skills | Runs |
|---|---|---|
| foundation | clone-sibling-repos, setup-local-env, scaffold-infrastructure, check-prerequisites, authenticate-aws, authenticate-databricks, check-cicd-prerequisites, setup-remote-backend, configure-github-oidc, create-cicd-workflows, open-terraform-pr | Once per engagement; `open-terraform-pr` on every change after that |
| platform | create-workspace, create-catalog, manage-catalog-access, create-volume | Per resource, on the independent (non-pattern) path |
| organization | manage-organization (router), discover-org-structure, map-org-pattern, build-pattern-module, plan-org-deployment, deploy-organization, discover/deploy-business-unit, discover/deploy-line-of-business, discover/deploy-environment-tier | Whole-org rollout, then day-two growth |
| governance | scaffold-pr-security-scan, audit-repo-security, author-accelerator-skill | Anytime, any repo; no dependency on the other layers |

## 2. Foundation: scaffold, then CI/CD, then the first real apply

`clone-sibling-repos` and `setup-local-env` manage the accelerator's own environment.
`scaffold-infrastructure` and `check-prerequisites` (with `authenticate-aws` and
`authenticate-databricks` as its drill-downs) set up the Terraform project inside the sibling
`databricks` repo and confirm it can run. They stop at "the project exists and terraform can run
against it"; they create no real infrastructure.

CI/CD comes **before** any real infrastructure. By the time anything real is created, state
already lives in the S3 backend, so there is no local-state deployment to migrate later and no
history split between local and remote. An earlier version ran workspace creation straight after
scaffolding; the first apply then wrote to local state and had to be migrated, which added risk
and a step for no benefit.

A GitHub Actions runner is not a laptop: it has no local state file, no `~/.aws` profile, no
`~/.databrickscfg` OAuth session. Each needs a headless replacement, which is why there are three
setup skills before any workflow file:

- No shared state → a remote S3 backend every run reads (`setup-remote-backend`).
- A human's browser login → OIDC federation, so GitHub issues a short-lived token traded for AWS
  credentials, with no long-lived key stored anywhere (`configure-github-oidc`).
- Nothing to trigger on → the workflow files (`create-cicd-workflows`).

Order: `check-cicd-prerequisites` to see what is missing → whichever of `setup-remote-backend` /
`configure-github-oidc` it points at → `create-cicd-workflows` last, since the workflows assume
the backend and OIDC role exist. Re-run `check-cicd-prerequisites` after each step. Once it is all
green, platform and organization skills can run, and from then on `open-terraform-pr` is how every
Terraform change reaches the pipeline.

## 3. Platform: one skill per resource type

Each platform skill owns one resource type through a shared module, `for_each`, and a committed
`*.auto.tfvars` map. Adding instance #2 and beyond is a single edit to that file — never a CI
workflow or repo-variable change. Account-scoped resources (workspaces, groups) use the
`databricks.mws` provider; workspace-scoped ones (catalogs, grants, volumes) use the default
provider, which is why `docs/known-issues/default-provider-target.md` matters to them.

## 4. Organization: whole-org pipeline and day-two skills

`discover-org-structure` → `map-org-pattern` (calling `build-pattern-module` only when no
registered pattern fits) → `plan-org-deployment` → `deploy-organization` model and roll out an
entire organization. In practice this is often the first thing a new engagement runs; its output
feeds the patterns' modules and, for the independent path, the platform skills.

The day-two pairs exist because re-discovering and re-mapping a whole org to add one unit, one
catalog, or one tier would be wasteful and would re-open settled decisions. Each pair is
discover-then-deploy, and both halves run, in that order. They assume the org's
`org-structure.yaml` and `databricks-mapping.md` exist and its pattern is chosen; they never
choose or change a pattern.

- **Business unit** (`discover-business-unit`, `deploy-business-unit`): adds one unit or shared
  department, **workspace only**, and only its **first (lowest) tier**.
- **Line of business** (`discover-line-of-business`, `deploy-line-of-business`): adds one catalog
  to one (unit × tier) whose workspace is already `RUNNING`. A unit with no LOB split still gets
  exactly one domain-only catalog through the same skills. A LOB needed on several tiers means one
  run per tier.
- **Environment tier** (`discover-environment-tier`, `deploy-environment-tier`): adds one tier to
  a unit that already has a lower tier deployed, `dev` before `stg` before `prod`, workspace only.
  Catalogs at a lower tier do not carry over; each is created at the new tier through the
  line-of-business pair.

Under `01-pattern`, each (unit × tier) is its own Terraform unit: its own `unit_key`
(`<bu_key>_<env>`), workspace, and scaffolded file. Workspaces and their catalogs always land in
separate PRs; see `docs/known-issues/two-phase-unit-rollout.md`. `manage-organization` routes
between all of these from what is actually on disk.

## 5. Rules that apply across a layer

- **Foundation CI/CD** targets GitHub Actions only, and only the `databricks/infrastructure`
  project (not application code). No skill types, echoes, or stores a secret; with OIDC and
  Workload Identity Federation there is none, and on the PAT/OAuth-M2M fallback the one secret is
  set by the user with `gh secret set` in their own terminal.
- **No skill runs `terraform apply` outside the reviewed path**: changes reach real
  infrastructure through a PR, its posted plan, human review, and the apply workflow. No skill
  pushes to `main` or merges a PR.
- **Organization skills** never invent org structure the user did not state, never force an org
  onto a pattern that does not fit, never claim capabilities not built (row/column masking,
  service-principal groups), and keep every `prod` name compliant with
  `databricks/docs/naming-conventions.md` on paper before anything is submitted.
- **Examples stay generic** across all layers; both repos are public.
