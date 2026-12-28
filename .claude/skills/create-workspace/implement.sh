#!/usr/bin/env bash
# Idempotent scaffold of the Terraform resources that provision Databricks-on-AWS
# workspaces (Databricks-managed VPC): account-level provider, plus a reusable
# modules/workspace module (cross-account IAM role, root S3 bucket, the
# databricks_mws_* resources) instantiated via for_each over a `workspaces` map
# variable. Never overwrites files that already exist -- this includes the
# workspaces map itself: a brand-new workspace is added by editing the committed
# workspaces.auto.tfvars directly (see SKILL.md Step 1), not by this script,
# same way actual values never came from this script before modularization.
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"
MODULE_DIR="$INFRA_DIR/modules/workspace"
TEMPLATES="$SKILL_DIR/templates"

if [ ! -d "$INFRA_DIR" ]; then
  echo "Error: infrastructure/ not found at $INFRA_DIR" >&2
  echo "Run the scaffold-infrastructure skill first." >&2
  exit 1
fi

WROTE_ANY=0

# Terraform allows only ONE required_providers block per module -- versions.tf
# (owned by scaffold-infrastructure) already has one, so hashicorp/time
# (needed for the time_sleep.iam_propagation resource below) is inserted into
# it rather than declared in a second `terraform` block, which errors with
# "Duplicate required providers configuration". Coupled to the exact
# structure 3.1's init.sh writes -- fine, since these are sibling skills in
# the same group.
if [ -f "$INFRA_DIR/versions.tf" ] && ! grep -q 'hashicorp/time' "$INFRA_DIR/versions.tf" 2>/dev/null; then
  awk '
    /version[[:space:]]*=[[:space:]]*"~> 5\.0"/ {
      print
      getline
      print
      print "    time = {"
      print "      source  = \"hashicorp/time\""
      print "      version = \"~> 0.11\""
      print "    }"
      next
    }
    { print }
  ' "$INFRA_DIR/versions.tf" > "$INFRA_DIR/versions.tf.tmp" && mv "$INFRA_DIR/versions.tf.tmp" "$INFRA_DIR/versions.tf"
  echo "Added hashicorp/time to versions.tf's required_providers (needed for time_sleep.iam_propagation)."
  WROTE_ANY=1
fi

if [ -f "$INFRA_DIR/mws_provider.tf" ]; then
  echo "mws_provider.tf already exists -- reusing it as-is, not overwritten."
else
  cat "$TEMPLATES/infrastructure/mws_provider.tf" > "$INFRA_DIR/mws_provider.tf"
  echo "Created $INFRA_DIR/mws_provider.tf"
  WROTE_ANY=1
fi

if [ -d "$MODULE_DIR" ] && [ -f "$MODULE_DIR/main.tf" ]; then
  echo "modules/workspace/ already exists -- reusing it as-is, not overwritten."
else
  mkdir -p "$MODULE_DIR"

  cat "$TEMPLATES/infrastructure/modules/workspace/versions.tf" > "$MODULE_DIR/versions.tf"

  cat "$TEMPLATES/infrastructure/modules/workspace/variables.tf" > "$MODULE_DIR/variables.tf"

  cat "$TEMPLATES/infrastructure/modules/workspace/main.tf" > "$MODULE_DIR/main.tf"

  cat "$TEMPLATES/infrastructure/modules/workspace/outputs.tf" > "$MODULE_DIR/outputs.tf"

  echo "Created $MODULE_DIR/{versions,variables,main,outputs}.tf"
  WROTE_ANY=1
fi

if [ -f "$INFRA_DIR/workspaces.tf" ]; then
  echo "workspaces.tf already exists -- reusing it as-is, not overwritten."
else
  cat "$TEMPLATES/infrastructure/workspaces.tf" > "$INFRA_DIR/workspaces.tf"
  echo "Created $INFRA_DIR/workspaces.tf"
  WROTE_ANY=1
fi

if grep -q '^variable "workspaces"' "$INFRA_DIR/variables.tf" 2>/dev/null; then
  echo "variables.tf already declares the workspaces map -- not touched."
else
  cat "$TEMPLATES/append/variables.workspaces.tf" >> "$INFRA_DIR/variables.tf"
  echo "Appended the workspaces variable to $INFRA_DIR/variables.tf"
  WROTE_ANY=1
fi

if grep -q '^output "workspace_urls"' "$INFRA_DIR/outputs.tf" 2>/dev/null; then
  echo "outputs.tf already has the aggregated workspace outputs -- not touched."
else
  cat "$TEMPLATES/append/outputs.workspace_urls.tf" >> "$INFRA_DIR/outputs.tf"
  echo "Appended aggregated workspace outputs to $INFRA_DIR/outputs.tf"
  WROTE_ANY=1
fi

echo
if [ "$WROTE_ANY" -eq 1 ]; then
  echo "Workspace module scaffolded. Next: add a real entry to the committed"
  echo "workspaces.auto.tfvars (and account.auto.tfvars, first time only) per SKILL.md"
  echo "Step 1, then run deploy.sh."
else
  echo "Nothing to do -- module and workspaces.tf already scaffolded. To add a workspace,"
  echo "edit workspaces.auto.tfvars directly (Step 1) -- this script has nothing left to do."
fi
