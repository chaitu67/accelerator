# IAM propagation delay on first apply

Applies to: `create-workspace`, `create-catalog`, and anything else that creates an IAM role and
then has Databricks validate it in the same apply.

**Symptom.** The apply fails on the Databricks resource that uses a role created moments earlier
(`databricks_mws_credentials` for workspaces, `databricks_storage_credential` for catalogs), with
a credential-validation error, even though the IAM role and policy were created successfully.

**Cause.** Databricks validates the role by actually assuming it, and IAM is eventually
consistent, so the assume-role can fail for a few seconds right after the policy is attached.

**Built-in mitigation.** The modules include a `time_sleep.iam_propagation` resource (30s) that
the Databricks credential resource depends on.

**Recovery.** If it still fails, the role and policy are already in state. Re-run plan, then
apply (or re-run the pipeline). Nothing needs to be recreated, and the plan should not be
changed to work around it.
