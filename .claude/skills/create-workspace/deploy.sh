#!/usr/bin/env bash
# Deploys the new-workspace resources scaffolded by implement.sh.
#
# Two explicit steps, never combined into one unattended apply:
#   deploy.sh plan   (default) -- terraform init + plan, saves ./tfplan for review
#   deploy.sh apply             -- applies exactly the reviewed ./tfplan
#
# Also checks/triggers ACCOUNT-LEVEL Databricks auth (distinct from the
# workspace-level auth manage-auth sets up) -- creating a
# workspace is an account-admin operation against accounts.cloud.databricks.com.
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"
ACTION="${1:-plan}"

if [ "$ACTION" != "plan" ] && [ "$ACTION" != "apply" ]; then
  echo "Usage: deploy.sh [plan|apply]  (default: plan)" >&2
  exit 1
fi

for bin in terraform databricks aws; do
  command -v "$bin" >/dev/null 2>&1 || { echo "$bin not on PATH -> run the setup-local-env skill first." >&2; exit 1; }
done

if [ ! -f "$INFRA_DIR/modules/workspace/main.tf" ]; then
  echo "modules/workspace/main.tf not found in $INFRA_DIR -> run implement.sh in this skill first." >&2
  exit 1
fi
if [ ! -f "$INFRA_DIR/workspaces.auto.tfvars" ]; then
  echo "workspaces.auto.tfvars not found -> add at least one workspace entry first (see SKILL.md Step 1)." >&2
  exit 1
fi

# Auth comes from accelerator/.env (docs/auth-standard.md, scripts/lib/auth.sh). The account
# this repo deploys to (committed account.auto.tfvars) must be the one .env logs in to.
. "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
auth_init || exit 1
env_require DATABRICKS_ACCOUNT_ID || { echo "Account-level deploys need DATABRICKS_ACCOUNT_ID in .env -> run the manage-auth skill." >&2; exit 1; }

ACCOUNT_ID="$(grep -hE '^databricks_account_id' "$INFRA_DIR/account.auto.tfvars" 2>/dev/null \
  | head -1 | sed -E 's/^databricks_account_id[[:space:]]*=[[:space:]]*"([^"]*)".*/\1/')"
if [ -z "$ACCOUNT_ID" ]; then
  echo "databricks_account_id is not set in account.auto.tfvars -> get it from the Account Console (top right) and set it first." >&2
  exit 1
fi
auth_check_account_id "$ACCOUNT_ID" || exit 1

echo "== Checking authentication: AWS, Databricks account and workspace =="
echo "(Account-level operations need an ACCOUNT ADMIN, not just a workspace admin/user.)"
auth_ensure aws databricks || exit 1
auth_terraform_vars || exit 1

# Check every workspace's root_bucket (workspaces.auto.tfvars can define more than one).
BUCKETS="$(grep -oE 'root_bucket[[:space:]]*=[[:space:]]*"[^"]+"' "$INFRA_DIR/workspaces.auto.tfvars" 2>/dev/null \
  | sed -E 's/^root_bucket[[:space:]]*=[[:space:]]*"([^"]+)"$/\1/')"
for BUCKET in $BUCKETS; do
  if aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1; then
    echo
    echo "WARNING: S3 bucket '$BUCKET' already exists and is reachable with your AWS credentials." >&2
    echo "S3 bucket names are globally unique across ALL AWS accounts -- if apply fails with a" >&2
    echo "'BucketAlreadyExists' error, pick a different root_bucket value for that workspace." >&2
  fi
done

cd "$INFRA_DIR" || exit 1
echo
echo "== terraform init =="
if ! terraform init -input=false; then
  echo
  echo "terraform init failed (see errors above) -- fix the configuration and re-run." >&2
  exit 1
fi

if [ "$ACTION" = "plan" ]; then
  echo
  echo "== terraform plan =="
  if ! terraform plan -input=false -out=tfplan; then
    echo
    echo "terraform plan failed (see errors above) -- nothing saved, nothing to apply." >&2
    exit 1
  fi
  echo
  echo "Plan saved to $INFRA_DIR/tfplan. Review the resources above -- this creates real,"
  echo "billed AWS + Databricks infrastructure. Once you're ready, run:"
  echo "  bash $SKILL_DIR/deploy.sh apply"
else
  if [ ! -f tfplan ]; then
    echo "No saved plan at $INFRA_DIR/tfplan -> run 'deploy.sh plan' first and review it before applying." >&2
    exit 1
  fi
  echo
  echo "== terraform apply (from reviewed plan) =="
  terraform apply -input=false tfplan
  APPLY_STATUS=$?
  rm -f tfplan

  if [ "$APPLY_STATUS" -eq 0 ]; then
    echo
    echo "== Outputs =="
    terraform output
    echo
    echo "Workspace creation can take several minutes after apply reports success --" \
         "check workspace_statuses above, or the Account Console, until it's RUNNING."
  else
    echo
    echo "terraform apply failed (see errors above). Any resources it did create are safely" >&2
    echo "recorded in Terraform state (check 'terraform state list') -- nothing needs to be" >&2
    echo "recreated. The saved plan is now stale (state changed); re-run 'deploy.sh plan' to" >&2
    echo "see what's left, review it, then 'deploy.sh apply' again." >&2
    exit "$APPLY_STATUS"
  fi
fi
