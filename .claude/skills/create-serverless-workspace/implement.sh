#!/usr/bin/env bash
# Idempotent scaffold of the Terraform that provisions serverless-only Databricks-on-AWS
# workspaces (compute_mode = SERVERLESS): the account-level provider (shared with
# create-workspace; created only if missing) and a reusable modules/serverless_workspace
# instantiated via for_each over a `serverless_workspaces` map variable. Creates no AWS
# resources. Never overwrites existing files, and never writes real values: a new workspace
# is an entry in the committed serverless_workspaces.auto.tfvars (SKILL.md Step 1).
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"
MODULE_DIR="$INFRA_DIR/modules/serverless_workspace"
TEMPLATES="$SKILL_DIR/templates"

if [ ! -d "$INFRA_DIR" ]; then
  echo "Error: infrastructure/ not found at $INFRA_DIR" >&2
  echo "Run the scaffold-infrastructure skill first." >&2
  exit 1
fi

WROTE_ANY=0

# The account-level provider is shared with create-workspace: whichever skill runs first
# creates it, the other reuses it. Both templates are drift-checked against the same live file.
if [ -f "$INFRA_DIR/mws_provider.tf" ]; then
  echo "mws_provider.tf already exists -- reusing it as-is, not overwritten."
else
  cat "$TEMPLATES/infrastructure/mws_provider.tf" > "$INFRA_DIR/mws_provider.tf"
  echo "Created $INFRA_DIR/mws_provider.tf"
  WROTE_ANY=1
fi

if [ -f "$MODULE_DIR/main.tf" ]; then
  echo "modules/serverless_workspace/ already exists -- reusing it as-is, not overwritten."
else
  mkdir -p "$MODULE_DIR"
  for f in versions variables main outputs; do
    cat "$TEMPLATES/infrastructure/modules/serverless_workspace/$f.tf" > "$MODULE_DIR/$f.tf"
  done
  echo "Created $MODULE_DIR/{versions,variables,main,outputs}.tf"
  WROTE_ANY=1
fi

if [ -f "$INFRA_DIR/serverless_workspaces.tf" ]; then
  echo "serverless_workspaces.tf already exists -- reusing it as-is, not overwritten."
else
  cat "$TEMPLATES/infrastructure/serverless_workspaces.tf" > "$INFRA_DIR/serverless_workspaces.tf"
  echo "Created $INFRA_DIR/serverless_workspaces.tf"
  WROTE_ANY=1
fi

if grep -q '^variable "serverless_workspaces"' "$INFRA_DIR/variables.tf" 2>/dev/null; then
  echo "variables.tf already declares the serverless_workspaces map -- not touched."
else
  cat "$TEMPLATES/append/variables.serverless_workspaces.tf" >> "$INFRA_DIR/variables.tf"
  echo "Appended the serverless_workspaces variable to $INFRA_DIR/variables.tf"
  WROTE_ANY=1
fi

if grep -q '^output "serverless_workspace_urls"' "$INFRA_DIR/outputs.tf" 2>/dev/null; then
  echo "outputs.tf already has the serverless workspace outputs -- not touched."
else
  cat "$TEMPLATES/append/outputs.serverless_workspace_urls.tf" >> "$INFRA_DIR/outputs.tf"
  echo "Appended serverless workspace outputs to $INFRA_DIR/outputs.tf"
  WROTE_ANY=1
fi

echo
if [ "$WROTE_ANY" -eq 1 ]; then
  echo "Serverless workspace module scaffolded. Next: add a real entry to the committed"
  echo "serverless_workspaces.auto.tfvars (and account.auto.tfvars, first time only) per"
  echo "SKILL.md Step 1, then plan."
else
  echo "Nothing to do -- module and serverless_workspaces.tf already scaffolded. To add a"
  echo "workspace, edit serverless_workspaces.auto.tfvars directly (Step 1)."
fi
