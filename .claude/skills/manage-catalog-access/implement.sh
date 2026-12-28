#!/usr/bin/env bash
# Idempotent scaffold of the Terraform resources that manage Unity Catalog access:
# a reusable modules/group module (account-level databricks_group + members,
# instantiated via for_each over a `groups` map variable) plus root-level
# databricks_grants resources (workspace-scoped, for_each over a `catalog_grants`
# map variable) that grant those groups privileges on catalogs/schemas from
# modules/catalog. Never overwrites files that already exist -- this includes the
# groups/catalog_grants maps themselves: a new group or grant is added by editing
# the committed groups.auto.tfvars / catalog_access.auto.tfvars directly (see
# SKILL.md Step 1), not by this script.
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"
MODULE_DIR="$INFRA_DIR/modules/group"
TEMPLATES="$SKILL_DIR/templates"

if [ ! -d "$INFRA_DIR" ]; then
  echo "Error: infrastructure/ not found at $INFRA_DIR" >&2
  echo "Run the scaffold-infrastructure skill first." >&2
  exit 1
fi
if [ ! -f "$INFRA_DIR/account.auto.tfvars" ]; then
  echo "Error: account.auto.tfvars not found -> run create-workspace's Step 1 first" >&2
  echo "(databricks_account_id is shared with, and reused from, that file)." >&2
  exit 1
fi
if [ ! -f "$INFRA_DIR/modules/catalog/main.tf" ]; then
  echo "Error: modules/catalog/main.tf not found -> run create-catalog first" >&2
  echo "(catalog_access.tf's grants reference module.catalog outputs directly)." >&2
  exit 1
fi

WROTE_ANY=0

if [ -d "$MODULE_DIR" ] && [ -f "$MODULE_DIR/main.tf" ]; then
  echo "modules/group/ already exists -- reusing it as-is, not overwritten."
else
  mkdir -p "$MODULE_DIR"

  cat "$TEMPLATES/infrastructure/modules/group/versions.tf" > "$MODULE_DIR/versions.tf"

  cat "$TEMPLATES/infrastructure/modules/group/variables.tf" > "$MODULE_DIR/variables.tf"

  cat "$TEMPLATES/infrastructure/modules/group/main.tf" > "$MODULE_DIR/main.tf"

  cat "$TEMPLATES/infrastructure/modules/group/outputs.tf" > "$MODULE_DIR/outputs.tf"

  echo "Created $MODULE_DIR/{versions,variables,main,outputs}.tf"
  WROTE_ANY=1
fi

if [ -f "$INFRA_DIR/groups.tf" ]; then
  echo "groups.tf already exists -- reusing it as-is, not overwritten."
else
  cat "$TEMPLATES/infrastructure/groups.tf" > "$INFRA_DIR/groups.tf"
  echo "Created $INFRA_DIR/groups.tf"
  WROTE_ANY=1
fi

if [ -f "$INFRA_DIR/catalog_access.tf" ]; then
  echo "catalog_access.tf already exists -- reusing it as-is, not overwritten."
else
  cat "$TEMPLATES/infrastructure/catalog_access.tf" > "$INFRA_DIR/catalog_access.tf"
  echo "Created $INFRA_DIR/catalog_access.tf"
  WROTE_ANY=1
fi

if grep -q '^variable "groups"' "$INFRA_DIR/variables.tf" 2>/dev/null; then
  echo "variables.tf already declares the groups map -- not touched."
else
  cat "$TEMPLATES/append/variables.groups.tf" >> "$INFRA_DIR/variables.tf"
  echo "Appended the groups variable to $INFRA_DIR/variables.tf"
  WROTE_ANY=1
fi

if [ -f "$INFRA_DIR/workspace_entitlements.tf" ]; then
  echo "workspace_entitlements.tf already exists -- reusing it as-is, not overwritten."
else
  cat "$TEMPLATES/infrastructure/workspace_entitlements.tf" > "$INFRA_DIR/workspace_entitlements.tf"
  echo "Created $INFRA_DIR/workspace_entitlements.tf"
  WROTE_ANY=1
fi

if grep -q '^variable "service_principal_entitlements"' "$INFRA_DIR/variables.tf" 2>/dev/null; then
  echo "variables.tf already declares the service_principal_entitlements map -- not touched."
else
  cat "$TEMPLATES/append/variables.service_principal_entitlements.tf" >> "$INFRA_DIR/variables.tf"
  echo "Appended the service_principal_entitlements variable to $INFRA_DIR/variables.tf"
  WROTE_ANY=1
fi

if grep -q '^variable "catalog_grants"' "$INFRA_DIR/variables.tf" 2>/dev/null; then
  echo "variables.tf already declares the catalog_grants map -- not touched."
else
  cat "$TEMPLATES/append/variables.catalog_grants.tf" >> "$INFRA_DIR/variables.tf"
  echo "Appended the catalog_grants variable to $INFRA_DIR/variables.tf"
  WROTE_ANY=1
fi

if grep -q '^output "group_names"' "$INFRA_DIR/outputs.tf" 2>/dev/null; then
  echo "outputs.tf already has the group_names output -- not touched."
else
  cat "$TEMPLATES/append/outputs.group_names.tf" >> "$INFRA_DIR/outputs.tf"
  echo "Appended the group_names output to $INFRA_DIR/outputs.tf"
  WROTE_ANY=1
fi

echo
if [ "$WROTE_ANY" -eq 1 ]; then
  echo "Group/access module scaffolded. Next: add real entries to the committed"
  echo "groups.auto.tfvars and/or catalog_access.auto.tfvars per SKILL.md Step 1,"
  echo "then run deploy.sh."
else
  echo "Nothing to do -- module, groups.tf, and catalog_access.tf already scaffolded."
  echo "To add a group or grant, edit groups.auto.tfvars / catalog_access.auto.tfvars"
  echo "directly (Step 1) -- this script has nothing left to do."
fi
