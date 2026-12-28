---
name: discover-org-structure
description: Interviews the user one question at a time (or reads an org chart they provide) to build a generic organization model of business units, lines of business, shared departments, regions, and the environment tiers each needs. Use when the user wants to model or document an organization before building Databricks for it. Not for deciding workspaces or catalogs (use map-org-pattern).
metadata:
  layer: organization
  kind: workflow
  risk: writes-docs
  requires: []
---

# Discover organization structure

## Goal

Produce a confirmed, committed `org-structure.yaml` describing the organization: business units,
lines of business, shared/functional departments, cloud and regions, and which environment tiers
(`dev`/`stg`/`prod`) each unit actually needs. It only discovers and records structure: no
Databricks workspace/catalog/group naming (that is `map-org-pattern`) and no Terraform file is
touched. Its output feeds `map-org-pattern` and `plan-org-deployment`.

## When to use

### Use when

- The user wants to design, model, or document an organization's structure as a precursor to
  building Databricks infrastructure for it.
- The user hands over an org chart, corporate-structure writeup, or pasted description to turn
  into a model.
- An existing org model needs updating (a structural change across the org).

### Do not use when

- The org model exists and the user wants workspaces, catalogs, and groups decided — use
  `map-org-pattern`.
- The org is already discovered and mapped and the user wants one more business unit — use
  `discover-business-unit` then `deploy-business-unit`.
- The user is unsure which organization skill applies — use `manage-organization`.

## Inputs

### From the user

- **The org's structure** — the answers to the nine interview items in
  [interview-questions.md](interview-questions.md), or a document containing them. No default:
  never invent units.
- **Organization slug** — names the org's subfolder `<org-slug>`; suggest a short lowercase form of
  the name given.

### From the repo

- `<infra-repo>/docs/naming-conventions.md` — environment tiers and domain character rules the
  gathered vocabulary must line up with, since `map-org-pattern` later validates against it.
- `<infra-repo>/docs/organization/patterns.md` (if it exists) — only to see which org-instance
  folders already exist under each pattern (`docs/organization/<N>-pattern/<org-slug>/`), not to
  pick a pattern.
- An existing `org-structure.yaml` for this org slug, under whichever pattern folder it lives in.

### From upstream skills

- None.

## Prerequisites

- [ ] The infra repo is present (established by `clone-sibling-repos`) and
  `<infra-repo>/docs/naming-conventions.md` exists; read it if not already in this conversation.

## Workflow

Copy this checklist and tick it off as you go:

```
- [ ] Step 1: Check for an existing model
- [ ] Step 2: Gather the org model
- [ ] Step 3: Write org-structure.yaml
- [ ] Step 4: Validate
```

### Step 1: Check for an existing model

Skim `<infra-repo>/docs/organization/patterns.md` (if it exists) for existing org folders. Look for
an `org-structure.yaml` for this org's slug. If one exists, this is an **update**, not a fresh
discovery: show the user the current model and ask what is changing rather than re-asking
everything.

### Step 2: Gather the org model

Ask the items in [interview-questions.md](interview-questions.md), in order. This is a
conversation, not a form and not a batch questionnaire:

- Ask **one question at a time, via the `AskUserQuestion` tool (a pop-up)**, and wait for the
  answer before the next. Never send the whole list as plain chat text, and never substitute plain
  text for the pop-up on any interview item.
- For fields with natural common choices (environment tiers, cloud region, a role vocabulary),
  offer those as options. For open-ended fields (organization name, a BU/LOB/department's name or
  slug, sensitivity notes), offer a couple of illustrative examples as options and rely on the
  tool's built-in "Other" free-text choice for the real answer.
- Follow up in plain chat where an answer's shape is unclear (fine for a clarifying follow-up, not
  for the next interview item). Don't force-fit an org that doesn't cleanly have all these layers.

**Exception — a document.** If the user hands over an org chart or structure description, extract
every field from it in one pass, then confirm the extraction back to them (field by field or as
one summary) before writing anything. Such documents are often aspirational or illustrative, not
literal; confirm rather than transcribe blindly.

### Step 3: Write org-structure.yaml

Write (or update) `<infra-repo>/docs/organization/01-pattern/<org-slug>/org-structure.yaml`.
`01-pattern` is the default location (the first defined pattern); `map-org-pattern` may relocate
the org's whole folder once it decides which pattern actually applies. Every org gets its own
subfolder, even when several orgs share a pattern; never write two orgs' files into one flat
folder. Create `<infra-repo>/docs/organization/` if it does not exist. In the comments, "interview item N"
(or "Phase 1 item N" in older files) means item N of the interview.

```yaml
organization:
  name: <string>                    # label only, see interview item 1
  cloud: aws
  regions: [<region>, ...]          # every region in scope, from item 6
  environment_tiers: [dev, stg, prod]   # subset actually in use org-wide, from item 7
  environment_regions:              # from item 8 -- REQUIRED whenever regions has >1 entry;
    dev: <region>                   # omit this whole map entirely for a single-region org
    stg: <region>
    prod: <region>
  dr:                                # optional; omit entirely if no DR requirement was stated
    region: <region>                # the standby region, from item 8's DR sub-question
    tiers: [<tier>, ...]             # which environment tier(s) get a workspace-only standby
                                      # there -- workspace only, no catalogs via this pipeline;
                                      # "full duplicate" (its own catalogs, region-qualified
                                      # naming) is a distinct, larger ask this pipeline doesn't
                                      # build -- don't record it here if that's what was meant

business_units:
  - key: <slug>                     # e.g. sales, marketing, finance, analytics, risk
    name: <display name>
    environments: [dev, prod]       # subset of environment_tiers this BU needs, from item 9
    region_overrides: {}            # only if item 9 surfaced one, e.g. { prod: <region> };
                                     # omit entirely otherwise -- don't invent one
    lines_of_business:
      - key: <slug>                 # optional level; omit list entirely if BU has no LOB split
        name: <display name>
    sensitivity_notes: []           # verbatim flags from interview item 5, or omit if none

shared_departments:
  - key: <slug>                     # e.g. platform, risk_compliance, finance_ops
    name: <display name>
    environments: [<tiers>]         # from item 9
    region_overrides: {}            # same as business_units, only if stated
    scope: [<business_unit key>, ...]   # which BUs this department needs access across
    sensitivity_notes: []
```

### Step 4: Validate

Check the written file against the answers: every stated BU, LOB, and department present and
nothing unstated added; every unit has its own `environments` list; `environment_regions` present
whenever `regions` has more than one entry; `dr` and `region_overrides` present only if stated.
Show the user the final model and fix anything they correct, then re-check. Stop here — do not
move into mapping questions.

## Outputs

### Files changed

- `<infra-repo>/docs/organization/01-pattern/<org-slug>/org-structure.yaml` — created or updated;
  **committed, not gitignored** (none of it is secret, same as every `*.auto.tfvars` file the
  platform skills produce).

### Report to the user

- The file path and a summary of the model: units, LOBs, shared departments, tiers per unit,
  regions, and any DR standby.
- Sensitivity flags that may not be enforceable yet (row/column masking).
- Next step: `map-org-pattern`.

## Verification

- Read the YAML back and confirm it parses and matches the confirmed answers, unit by unit.

## Rules

### Always

- Ask one interview item per message, via `AskUserQuestion`, even for open-ended fields.
- Confirm a document extraction with the user before writing.
- Ask per BU/department which environment tiers it needs, in item 9 once the full unit list is
  known — not interleaved into the structure questions (items 3 and 4).
- Set `environment_regions` whenever more than one region is in scope; every workspace
  `map-org-pattern` maps later needs one concrete region, and there is no sensible default.
- Ask whether a real company name is the user's own org or an illustrative reference.

### Never

- Never ask more than one interview item in a single message, except when extracting from a
  document the user already handed over.
- Never ask an interview item as plain chat text.
- Never proceed to `map-org-pattern`'s Databricks-mapping questions in the same breath; this
  skill's job ends at a confirmed org model.
- Never write a BU/LOB/department the user didn't state, and never drop one they did state for
  being "too small to matter".
- Never adopt a real company's name as the literal `organization.name` when it is an illustrative
  reference.
- Never assume all three environment tiers apply everywhere.

## Known issues

- Multi-cloud orgs: only the AWS portion is buildable with this project's skills; record the rest
  as documentation only.
- A "DR region" is ambiguous: only a workspace-only standby is buildable; a full duplicate with
  its own catalogs is not (Unity Catalog metastores are region-bound). Ask which is meant.

## References

- [interview-questions.md](interview-questions.md) — read: the nine interview items, their order,
  and why environments come last.
- `<infra-repo>/docs/naming-conventions.md` — read: tiers and domain character rules.
