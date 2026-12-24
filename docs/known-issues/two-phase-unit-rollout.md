# Brand-new pattern units roll out in two PRs

Applies to: `deploy-organization`, `deploy-business-unit`, `deploy-environment-tier`,
`deploy-line-of-business`, and any pattern whose units each get a dedicated workspace
(check the pattern's `pattern-definition.md`; `01-pattern` does).

**Why.** A unit's line-of-business catalogs use a `databricks` provider scoped to that unit's own
workspace (for `01-pattern`, self-contained inside the module and parameterized by
`workspace.host` in the unit's `pattern<NN>_units.auto.tfvars` entry). That provider needs the
workspace's real host, which only exists once the workspace has been created and reports
`RUNNING`.

**Rule.**

1. **First PR:** the workspace only, as an entry with `host = null` and `catalogs = {}`.
2. Merge, apply, and wait for the workspace to be `RUNNING`; record its real URL.
3. **Second PR:** set `workspace.host` to the real URL and add the catalogs.

Never bundle "create the workspace" and "populate its catalogs" into one PR for a unit that has
never been applied, even when a deployment plan lists them as one line. Tell the user up front so
the second apply is expected rather than a surprise failure.

**Exceptions.** A pattern whose units share a workspace has no such split. DR standby workspaces
keep `catalogs = {}` permanently; they are not waiting for a second PR.
