#!/usr/bin/env bash
# Idempotent scaffold of the Terraform resources that provision Unity Catalog
# catalogs backed by external S3 storage: a reusable modules/catalog module
# (dedicated S3 bucket + IAM role + storage credential + external location +
# catalog + schemas per instance) instantiated via for_each over a `catalogs` map
# variable. Never overwrites files that already exist -- this includes the
# catalogs map itself: a new catalog is added by editing the committed
# catalogs.auto.tfvars directly (see SKILL.md Step 2), not by this script.
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"
MODULE_DIR="$INFRA_DIR/modules/catalog"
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

WROTE_ANY=0

if [ -d "$MODULE_DIR" ] && [ -f "$MODULE_DIR/main.tf" ]; then
  echo "modules/catalog/ already exists -- reusing it as-is, not overwritten."
else
  mkdir -p "$MODULE_DIR"

  cat "$TEMPLATES/infrastructure/modules/catalog/versions.tf" > "$MODULE_DIR/versions.tf"

  cat "$TEMPLATES/infrastructure/modules/catalog/variables.tf" > "$MODULE_DIR/variables.tf"

  cat "$TEMPLATES/infrastructure/modules/catalog/main.tf" > "$MODULE_DIR/main.tf"

  cat "$TEMPLATES/infrastructure/modules/catalog/outputs.tf" > "$MODULE_DIR/outputs.tf"

  echo "Created $MODULE_DIR/{versions,variables,main,outputs}.tf"
  WROTE_ANY=1
fi

if [ -f "$INFRA_DIR/catalogs.tf" ]; then
  echo "catalogs.tf already exists -- reusing it as-is, not overwritten."
else
  cat "$TEMPLATES/infrastructure/catalogs.tf" > "$INFRA_DIR/catalogs.tf"
  echo "Created $INFRA_DIR/catalogs.tf"
  WROTE_ANY=1
fi

if grep -q '^variable "catalogs"' "$INFRA_DIR/variables.tf" 2>/dev/null; then
  echo "variables.tf already declares the catalogs map -- not touched."
else
  cat "$TEMPLATES/append/variables.catalogs.tf" >> "$INFRA_DIR/variables.tf"
  echo "Appended the catalogs variable to $INFRA_DIR/variables.tf"
  WROTE_ANY=1
fi

if grep -q '^output "catalog_names"' "$INFRA_DIR/outputs.tf" 2>/dev/null; then
  echo "outputs.tf already has the aggregated catalog outputs -- not touched."
else
  cat "$TEMPLATES/append/outputs.catalog_names.tf" >> "$INFRA_DIR/outputs.tf"
  echo "Appended aggregated catalog outputs to $INFRA_DIR/outputs.tf"
  WROTE_ANY=1
fi

echo
if [ "$WROTE_ANY" -eq 1 ]; then
  echo "Catalog module scaffolded. Next: add a real entry to the committed"
  echo "catalogs.auto.tfvars per SKILL.md Step 2, then run deploy.sh."
else
  echo "Nothing to do -- module and catalogs.tf already scaffolded. To add a catalog,"
  echo "edit catalogs.auto.tfvars directly (Step 2) -- this script has nothing left to do."
fi
