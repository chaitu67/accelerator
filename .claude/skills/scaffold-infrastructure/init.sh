#!/usr/bin/env bash
# Idempotent scaffold for the infra repo's infrastructure/ Terraform project.
# If infrastructure/ already exists, it is left untouched and reused as-is.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"

if [ ! -d "$INFRA_REPO" ]; then
  echo "Error: infra repo not found at $INFRA_REPO" >&2
  echo "Run the clone-sibling-repos skill first to check it out as a sibling of accelerator." >&2
  exit 1
fi

if [ -d "$INFRA_DIR" ]; then
  echo "infrastructure/ already exists at $INFRA_DIR — reusing it as-is, nothing scaffolded."
  exit 0
fi

echo "Creating Terraform project at $INFRA_DIR"
mkdir -p "$INFRA_DIR"

cat > "$INFRA_DIR/versions.tf" <<'EOF'
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.0"
    }
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}
EOF

cat > "$INFRA_DIR/backend.tf" <<'EOF'
# Local state is used today (no backend block below = local backend).
#
# To move to a remote S3 backend later, uncomment and fill in the values below,
# then run `terraform init -migrate-state` to migrate existing local state:
#
# terraform {
#   backend "s3" {
#     bucket         = "<state-bucket-name>"
#     key            = "databricks/infrastructure/terraform.tfstate"
#     region         = "<aws-region>"
#     dynamodb_table = "<lock-table-name>"
#     encrypt        = true
#   }
# }
EOF

cat > "$INFRA_DIR/providers.tf" <<'EOF'
provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile
}

provider "databricks" {
  # profile-based OAuth (local use, default) vs. github-oidc workload identity
  # federation (GitHub Actions CI, set via TF_VAR_databricks_auth_type -- see
  # configure-github-oidc). profile is left null under github-oidc so it
  # doesn't try to load a local CLI profile that doesn't exist on a CI runner.
  auth_type = var.databricks_auth_type
  profile   = var.databricks_auth_type == null ? var.databricks_profile : null
  client_id = var.databricks_client_id
  host      = var.databricks_host
  token     = var.databricks_token
}
EOF

cat > "$INFRA_DIR/variables.tf" <<'EOF'
variable "aws_region" {
  description = "AWS region to deploy Databricks-related infrastructure into."
  type        = string
  default     = "us-east-1"
}

variable "aws_profile" {
  description = "AWS CLI profile (local runs only). Set by the accelerator's deploy scripts from AWS_PROFILE in accelerator/.env via -var (empty for access-key auth = default credential chain); do not set it in a tfvars file. Null in CI (OIDC)."
  type        = string
  default     = null
}

variable "databricks_profile" {
  description = "Databricks CLI profile for the default (workspace) provider, local runs only. Set by the accelerator's deploy scripts from DATABRICKS_WORKSPACE_PROFILE in accelerator/.env via -var; do not set it in a tfvars file. Ignored under github-oidc."
  type        = string
  default     = "DEFAULT"
}

variable "databricks_host" {
  description = "Databricks workspace URL, e.g. https://<workspace>.cloud.databricks.com. Locally set from DATABRICKS_WORKSPACE_HOST in accelerator/.env via -var; in CI from the DATABRICKS_HOST repo variable."
  type        = string
  default     = null
}

variable "databricks_token" {
  description = "Databricks personal access token, only used if databricks_host is also set. Pass via TF_VAR_databricks_token or a gitignored .tfvars file -- never commit it. Leave null to use databricks_profile (OAuth) instead."
  type        = string
  sensitive   = true
  default     = null
}

variable "databricks_auth_type" {
  description = "Explicit Databricks provider auth type override. Set to \"github-oidc\" for GitHub Actions workload identity federation (paired with databricks_client_id below; no stored secret) -- set via TF_VAR_databricks_auth_type in the GitHub Actions workflow, per the accelerator's CI/CD skills (configure-github-oidc, create-cicd-workflows). Leave null for local use, which falls back to databricks_profile (or databricks_host/databricks_token)."
  type        = string
  default     = null
}

variable "databricks_client_id" {
  description = "Application ID (client ID -- not a secret) of the Databricks service principal used for GitHub Actions workload identity federation. Only read when databricks_auth_type = \"github-oidc\"; set via TF_VAR_databricks_client_id (a plain GitHub Actions repo variable, since it grants no access by itself)."
  type        = string
  default     = null
}
EOF

cat > "$INFRA_DIR/main.tf" <<'EOF'
# Databricks infrastructure resources go here.
# Intentionally empty — real resources are added by the platform skills (create-workspace,
# create-catalog, ...), after this scaffold and the CI/CD foundation are in place.
EOF

cat > "$INFRA_DIR/outputs.tf" <<'EOF'
# Outputs for downstream skills/consumers go here as resources are added.
EOF

cat > "$INFRA_DIR/terraform.tfvars.example" <<'EOF'
# Optional. Copy to terraform.tfvars (gitignored) only to override a non-auth default.
aws_region = "us-east-1"

# Auth is NOT configured here. Local runs take every profile, host and credential from the
# accelerator repo's gitignored .env (its manage-auth skill), and the deploy scripts pass them as
# -var flags, which override any value in this file. CI uses OIDC. So do not set aws_profile,
# databricks_profile, databricks_account_profile, databricks_host or databricks_token here.
EOF

cat > "$INFRA_DIR/.gitignore" <<'EOF'
.terraform/
*.tfstate
*.tfstate.*
terraform.tfvars
override.tf
override.tf.json
crash.log
EOF

echo "Terraform project scaffolded at $INFRA_DIR"
