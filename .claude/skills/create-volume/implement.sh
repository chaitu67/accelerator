#!/usr/bin/env bash
# Idempotent scaffold of the Terraform resources that provision Unity Catalog
# volumes inside an existing catalog/schema: a reusable modules/volume module
# (one databricks_volume resource per instance) instantiated via for_each over
# a `volumes` map variable. Never overwrites files that already exist -- this
# includes the volumes map itself: a new volume is added by editing the
# committed volumes.auto.tfvars directly (see SKILL.md Step 1), not by this
# script.
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"
MODULE_DIR="$INFRA_DIR/modules/volume"
TEMPLATES="$SKILL_DIR/templates"

if [ ! -d "$INFRA_DIR" ]; then
  echo "Error: infrastructure/ not found at $INFRA_DIR" >&2
  echo "Run the scaffold-infrastructure skill first." >&2
  exit 1
fi
if [ ! -f "$INFRA_DIR/modules/catalog/main.tf" ]; then
  echo "Error: modules/catalog/main.tf not found -> run create-catalog first" >&2
  echo "(volumes.tf references module.catalog[...] outputs directly)." >&2
  exit 1
fi

WROTE_ANY=0

if [ -d "$MODULE_DIR" ] && [ -f "$MODULE_DIR/main.tf" ]; then
  echo "modules/volume/ already exists -- reusing it as-is, not overwritten."
else
  mkdir -p "$MODULE_DIR"

  cat "$TEMPLATES/infrastructure/modules/volume/versions.tf" > "$MODULE_DIR/versions.tf"

  cat "$TEMPLATES/infrastructure/modules/volume/variables.tf" > "$MODULE_DIR/variables.tf"

  cat "$TEMPLATES/infrastructure/modules/volume/main.tf" > "$MODULE_DIR/main.tf"

  cat "$TEMPLATES/infrastructure/modules/volume/outputs.tf" > "$MODULE_DIR/outputs.tf"

  echo "Created $MODULE_DIR/{versions,variables,main,outputs}.tf"
  WROTE_ANY=1
fi

if [ -f "$INFRA_DIR/volumes.tf" ]; then
  echo "volumes.tf already exists -- reusing it as-is, not overwritten."
else
  cat "$TEMPLATES/infrastructure/volumes.tf" > "$INFRA_DIR/volumes.tf"
  echo "Created $INFRA_DIR/volumes.tf"
  WROTE_ANY=1
fi

if grep -q '^variable "volumes"' "$INFRA_DIR/variables.tf" 2>/dev/null; then
  echo "variables.tf already declares the volumes map -- not touched."
else
  cat "$TEMPLATES/append/variables.volumes.tf" >> "$INFRA_DIR/variables.tf"
  echo "Appended the volumes variable to $INFRA_DIR/variables.tf"
  WROTE_ANY=1
fi

if grep -q '^output "volume_full_names"' "$INFRA_DIR/outputs.tf" 2>/dev/null; then
  echo "outputs.tf already has the aggregated volume outputs -- not touched."
else
  cat "$TEMPLATES/append/outputs.volume_full_names.tf" >> "$INFRA_DIR/outputs.tf"
  echo "Appended aggregated volume outputs to $INFRA_DIR/outputs.tf"
  WROTE_ANY=1
fi

echo
if [ "$WROTE_ANY" -eq 1 ]; then
  echo "Volume module scaffolded. Next: add a real entry to the committed"
  echo "volumes.auto.tfvars per SKILL.md Step 1, then run deploy.sh."
else
  echo "Nothing to do -- module and volumes.tf already scaffolded. To add a volume,"
  echo "edit volumes.auto.tfvars directly (Step 1) -- this script has nothing left to do."
fi
