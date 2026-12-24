# Why OIDC/federation instead of long-lived keys or tokens as GitHub secrets

A GitHub Actions runner has no `~/.aws` profile and no `~/.databrickscfg` OAuth session; a human's
`aws sso login` / `databricks auth login` browser session has to be replaced with something a
headless runner can use.

A static AWS access key or Databricks PAT pasted into a GitHub secret is a long-lived credential
that works forever (or until manually rotated) from anywhere it leaks. OIDC/workload identity
federation instead lets GitHub issue a short-lived, workflow-run-scoped token that AWS/Databricks
exchange for temporary credentials — there is no secret to leak, rotate, or accidentally log.
This is the recommended pattern on both sides:

- AWS: see `aws-actions/configure-aws-credentials`'s own docs for the trust model `setup-oidc.sh`
  sets up.
- Databricks: "Databricks strongly recommends using Workload Identity Federation to authenticate
  to Databricks from automated workloads, over alternatives such as OAuth client secrets or
  Personal Access Tokens, whenever possible" — straight from `databricks account
  service-principal-federation-policy --help`. `setup-databricks-federation.sh` implements
  exactly this.

## Why the AWS inline policy is scoped, not AdministratorAccess

CI running unattended on every PR/push is a materially different risk profile than the one-time
interactive `authenticate-aws` setup, where a broad policy is an acceptable workshop shortcut. The
Databricks workspace assignment is similarly minimal (`USER`, not `ADMIN`) by default.
