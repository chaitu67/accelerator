#!/usr/bin/env bash
# Idempotent setup of AWS IAM OIDC federation for GitHub Actions: the
# token.actions.githubusercontent.com provider (shared across all repos in
# this AWS account that use GitHub OIDC) plus a role trusted only by the
# given repo. Never creates or handles a static AWS access key.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"

REPO_SLUG="${1:-}"
APPLY_ENVIRONMENT="${2:-production}"

if [ -z "$REPO_SLUG" ]; then
  echo "Usage: setup-oidc.sh <owner/repo> [apply-environment-name]" >&2
  echo "  apply-environment-name must match terraform-apply.yml's job-level 'environment:'" >&2
  echo "  value (default \"production\") -- see create-cicd-workflows." >&2
  exit 1
fi

if ! command -v aws >/dev/null 2>&1; then
  echo "aws CLI not installed -> run the setup-local-env skill first." >&2
  exit 1
fi

# Local auth comes from accelerator/.env (docs/auth-standard.md).
# shellcheck source=../../../scripts/lib/auth.sh
. "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
auth_init
auth_ensure aws github

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
ROLE_NAME="github-actions-$(basename "$REPO_SLUG")-terraform"
OIDC_HOST="token.actions.githubusercontent.com"
OIDC_PROVIDER_ARN="arn:aws:iam::${ACCOUNT_ID}:oidc-provider/${OIDC_HOST}"

echo "== OIDC provider: $OIDC_HOST =="
if aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$OIDC_PROVIDER_ARN" >/dev/null 2>&1; then
  echo "already exists -- reusing it (shared across every repo using GitHub OIDC in this account)."
else
  # GitHub's OIDC token-signing certificate thumbprint. AWS no longer
  # actually validates this value against GitHub's cert for this specific
  # provider (it verifies the token signature directly), but the API still
  # requires a well-formed thumbprint list to create the provider.
  aws iam create-open-id-connect-provider \
    --url "https://${OIDC_HOST}" \
    --client-id-list "sts.amazonaws.com" \
    --thumbprint-list "6938fd4d98bab03faadb97b34396831e3780aea1" >/dev/null
  echo "created: $OIDC_PROVIDER_ARN"
fi

echo
echo "== IAM role: $ROLE_NAME (trusts only repo:$REPO_SLUG, pull_request or environment:$APPLY_ENVIRONMENT) =="
# GitHub's actual `sub` claim now embeds immutable owner/repo IDs by default --
# e.g. "repo:my-org@12345/my-repo@67890:pull_request", not the plain
# "repo:my-org/my-repo:pull_request" older docs/examples show. Confirmed via
# CloudTrail on a real denied AssumeRoleWithWebIdentity call: matching only
# the plain form silently fails auth with "Not authorized to perform
# sts:AssumeRoleWithWebIdentity" and no further detail in the Actions log --
# CloudTrail's recorded `userIdentity.userName` is what actually reveals the
# real subject string. Trusting both forms is defense in depth in case a
# repo/org ever has immutable-ID subjects disabled.
#
# Scoped to exactly the two subjects this repo's workflows ever actually
# present, rather than a blanket "repo:<slug>:*" wildcard (which would also
# trust workflow_dispatch, schedule, push to any other branch, any other
# environment, etc. -- none of which are used, but all of which a wildcard
# would still permit). Confirmed via CloudTrail against every historical
# AssumeRoleWithWebIdentity call from this repo: only ":pull_request" (from
# terraform-plan.yml / security-scan.yml) and ":environment:$APPLY_ENVIRONMENT"
# (from terraform-apply.yml's job-level `environment:` -- GitHub's OIDC
# subject reflects the environment name, not the ref, whenever a job
# specifies one) have ever appeared. If a workflow ever needs a genuinely new
# trigger context (a new environment name, a manually-dispatched workflow,
# etc.), that subject needs to be added here explicitly -- it will otherwise
# fail auth the same way a typo'd repo slug would, with the CloudTrail
# diagnostic approach above being how to confirm the real subject to add.
if command -v gh >/dev/null 2>&1; then
  OWNER_NAME="${REPO_SLUG%%/*}"
  REPO_NAME_ONLY="${REPO_SLUG##*/}"
  OWNER_ID="$(gh api "users/$OWNER_NAME" --jq .id 2>/dev/null || gh api "orgs/$OWNER_NAME" --jq .id 2>/dev/null || true)"
  REPO_ID="$(gh api "repos/$REPO_SLUG" --jq .id 2>/dev/null || true)"
fi

PLAIN_SUBJECTS="[\"repo:${REPO_SLUG}:pull_request\", \"repo:${REPO_SLUG}:environment:${APPLY_ENVIRONMENT}\"]"
if [ -n "${OWNER_ID:-}" ] && [ -n "${REPO_ID:-}" ]; then
  IMMUTABLE_PREFIX="repo:${OWNER_NAME}@${OWNER_ID}/${REPO_NAME_ONLY}@${REPO_ID}"
  echo "resolved immutable IDs -- trusting pull_request + environment:$APPLY_ENVIRONMENT subjects (plain and immutable-ID forms)."
  SUB_CONDITION="$(python3 -c "
import json
plain = json.loads('''$PLAIN_SUBJECTS''')
immutable = ['${IMMUTABLE_PREFIX}:pull_request', '${IMMUTABLE_PREFIX}:environment:${APPLY_ENVIRONMENT}']
print(json.dumps(plain + immutable))
")"
else
  echo "Warning: could not resolve owner/repo numeric IDs via gh -- trusting only the plain" >&2
  echo "subject forms. If GitHub Actions runs default to immutable-ID subjects for this repo," >&2
  echo "AssumeRoleWithWebIdentity will fail; re-run this script once gh is authenticated to add" >&2
  echo "the immutable-ID forms too." >&2
  SUB_CONDITION="$PLAIN_SUBJECTS"
fi

TRUST_POLICY="$(cat <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": { "Federated": "$OIDC_PROVIDER_ARN" },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "${OIDC_HOST}:aud": "sts.amazonaws.com",
          "${OIDC_HOST}:sub": $SUB_CONDITION
        }
      }
    }
  ]
}
EOF
)"

if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  echo "already exists -- updating trust policy to current repo/OIDC provider values."
  aws iam update-assume-role-policy --role-name "$ROLE_NAME" --policy-document "$TRUST_POLICY"
else
  aws iam create-role \
    --role-name "$ROLE_NAME" \
    --assume-role-policy-document "$TRUST_POLICY" \
    --description "GitHub Actions OIDC role for ${REPO_SLUG} (terraform plan/apply CI)" >/dev/null
  echo "created."
fi

ROLE_ARN="$(aws iam get-role --role-name "$ROLE_NAME" --query 'Role.Arn' --output text)"

# Apply is now gated at two independent layers: the workflow file itself
# (terraform-apply.yml only triggers on `push` to `main`, and its job
# specifies `environment: $APPLY_ENVIRONMENT`), and this IAM trust policy
# (only trusts the `environment:$APPLY_ENVIRONMENT` subject, not an arbitrary
# ref/branch). Plan is gated only by the workflow trigger (`pull_request`,
# any branch) -- there's no IAM-level branch restriction for plan, since
# reviewers need a plan on every PR regardless of source branch.
echo "(apply is scoped to the '$APPLY_ENVIRONMENT' environment at both the workflow level and the IAM trust policy)"

echo
echo "== Inline policy: terraform-backend-and-infra =="
# Scoped to what infrastructure/'s current resources need: the remote state
# backend (S3 + DynamoDB from setup-remote-backend) and the AWS resource
# types modules/workspace and modules/catalog manage (IAM role/policy, S3
# buckets for the workspace DBFS root and per-catalog Unity Catalog storage).
# Resource names for these buckets/roles aren't known ahead of time (they're
# user-chosen per deployment in workspaces.auto.tfvars/catalogs.auto.tfvars),
# so those actions are scoped by service+action and a naming-convention
# wildcard rather than a specific ARN -- still far narrower than
# AdministratorAccess. Re-run this script after infrastructure/ grows new AWS
# resource types (or new bucket-naming conventions) that need permissions not
# listed here -- confirmed missing once already: the Unity Catalog module's
# `*-uc-storage-*` buckets weren't covered until this comment/statement was
# added, so a real catalog apply through CI would have failed with
# AccessDenied on s3:CreateBucket despite working fine locally (local runs use
# a broader personal AWS profile, not this scoped role).
STATE_BUCKET=""
STATE_TABLE=""
STATE_REGION=""
if [ -f "$INFRA_DIR/backend.tf" ]; then
  # `|| true` on each: grep exits non-zero when a pattern has no match (e.g. dynamodb_table is
  # legitimately absent under S3-native locking) -- without it, `pipefail` would abort the whole
  # script right here even though an empty result is an expected, valid case.
  STATE_BUCKET="$(grep -oE 'bucket\s*=\s*"[^"]+"' "$INFRA_DIR/backend.tf" | head -1 | cut -d'"' -f2 || true)"
  STATE_TABLE="$(grep -oE 'dynamodb_table\s*=\s*"[^"]+"' "$INFRA_DIR/backend.tf" | head -1 | cut -d'"' -f2 || true)"
  STATE_REGION="$(grep -oE 'region\s*=\s*"[^"]+"' "$INFRA_DIR/backend.tf" | head -1 | cut -d'"' -f2 || true)"
fi

if [ -z "$STATE_BUCKET" ]; then
  echo "Warning: backend.tf has no active S3 backend yet (run setup-remote-backend first)." >&2
  echo "Attaching the policy without state-backend access for now -- re-run this script after 4.2." >&2
elif [ -z "$STATE_TABLE" ]; then
  echo "No dynamodb_table in backend.tf -- assuming S3-native locking (use_lockfile), no DynamoDB permissions needed."
fi

STATE_STATEMENTS="[]"
if [ -n "$STATE_BUCKET" ]; then
  STATE_STATEMENTS=$(cat <<EOF
[
  {
    "Sid": "TerraformStateBucket",
    "Effect": "Allow",
    "Action": ["s3:ListBucket"],
    "Resource": "arn:aws:s3:::${STATE_BUCKET}"
  },
  {
    "Sid": "TerraformStateObjects",
    "Effect": "Allow",
    "Action": ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"],
    "Resource": "arn:aws:s3:::${STATE_BUCKET}/*"
  }
]
EOF
  )
fi
if [ -n "$STATE_TABLE" ]; then
  STATE_STATEMENTS="$(echo "$STATE_STATEMENTS" | python3 -c "
import json,sys
stmts = json.load(sys.stdin)
stmts.append({
  'Sid': 'TerraformStateLock',
  'Effect': 'Allow',
  'Action': ['dynamodb:GetItem', 'dynamodb:PutItem', 'dynamodb:DeleteItem'],
  'Resource': 'arn:aws:dynamodb:${STATE_REGION}:${ACCOUNT_ID}:table/${STATE_TABLE}'
})
print(json.dumps(stmts))
")"
fi

# Destroy needs more than create: iam:ListInstanceProfilesForRole (role delete),
# s3:DeleteObject/DeleteObjectVersion (emptying a versioned bucket) and s3:DeleteBucketPolicy.
# Without them the apply that removes a workspace or catalog fails half way.
INFRA_STATEMENTS='[
  {
    "Sid": "WorkspaceCrossAccountIamRole",
    "Effect": "Allow",
    "Action": [
      "iam:CreateRole", "iam:GetRole", "iam:DeleteRole", "iam:TagRole",
      "iam:PutRolePolicy", "iam:GetRolePolicy", "iam:DeleteRolePolicy", "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies", "iam:ListInstanceProfilesForRole"
    ],
    "Resource": "arn:aws:iam::*:role/databricks-*"
  },
  {
    "Sid": "WorkspaceRootBucket",
    "Effect": "Allow",
    "Action": [
      "s3:CreateBucket", "s3:DeleteBucket", "s3:PutBucketPolicy", "s3:DeleteBucketPolicy",
      "s3:PutBucketPublicAccessBlock", "s3:PutBucketVersioning", "s3:PutEncryptionConfiguration"
    ],
    "Resource": "arn:aws:s3:::*dbfs-root*"
  },
  {
    "Sid": "WorkspaceRootBucketRead",
    "Effect": "Allow",
    "Action": ["s3:Get*", "s3:List*", "s3:DeleteObject", "s3:DeleteObjectVersion"],
    "Resource": ["arn:aws:s3:::*dbfs-root*", "arn:aws:s3:::*dbfs-root*/*"]
  },
  {
    "Sid": "CatalogStorageBucket",
    "Effect": "Allow",
    "Action": [
      "s3:CreateBucket", "s3:DeleteBucket", "s3:PutBucketPolicy", "s3:DeleteBucketPolicy",
      "s3:PutBucketPublicAccessBlock", "s3:PutBucketVersioning", "s3:PutEncryptionConfiguration"
    ],
    "Resource": "arn:aws:s3:::*uc-storage*"
  },
  {
    "Sid": "CatalogStorageBucketRead",
    "Effect": "Allow",
    "Action": ["s3:Get*", "s3:List*", "s3:DeleteObject", "s3:DeleteObjectVersion"],
    "Resource": ["arn:aws:s3:::*uc-storage*", "arn:aws:s3:::*uc-storage*/*"]
  }
]'

POLICY_DOCUMENT="$(python3 -c "
import json
state = json.loads('''$STATE_STATEMENTS''')
infra = json.loads('''$INFRA_STATEMENTS''')
print(json.dumps({'Version': '2012-10-17', 'Statement': state + infra}))
")"

aws iam put-role-policy \
  --role-name "$ROLE_NAME" \
  --policy-name "terraform-backend-and-infra" \
  --policy-document "$POLICY_DOCUMENT"
echo "attached/updated."

echo
echo "Role ARN: $ROLE_ARN"
echo "Next: run setup-secrets.sh $REPO_SLUG to record this ARN as a repo variable"
echo "and get the Databricks CI credential handoff command."
