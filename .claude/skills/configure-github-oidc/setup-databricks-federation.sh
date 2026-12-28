#!/usr/bin/env bash
# Idempotent setup of Databricks Workload Identity Federation for GitHub
# Actions: an account-level service principal, its workspace assignment, and
# two federation policies (one for pull_request-triggered plan runs, one for
# environment-gated apply runs). No Databricks secret is created or stored --
# GitHub's own OIDC token is exchanged for a Databricks token at run time.
#
# Usage: setup-databricks-federation.sh <owner/repo> [workspace-host|-] [environment] [account-profile]
#          [--grant-account-admin] [--assign-workspace] [--purpose NAME]
# The workspace host is optional: before the first workspace exists, CI only needs the
# account-level pieces. --grant-account-admin gives the CI service principal the account_admin
# role (needed to create workspaces and other account resources); run it only after the user
# confirms. --assign-workspace adds the service principal to a workspace Terraform does not
# manage; Terraform-managed workspaces get it through admin_service_principals instead.
#
# Requires account-level Databricks auth from accelerator/.env (DATABRICKS_ACCOUNT_ID and
# DATABRICKS_ACCOUNT_PROFILE, logged in by an account admin via manage-auth) -- this is
# account-admin territory, same as workspace creation.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Local auth comes from accelerator/.env (docs/auth-standard.md).
# shellcheck source=../../../scripts/lib/auth.sh
. "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
auth_init

GRANT_ACCOUNT_ADMIN=0
ASSIGN_WORKSPACE=0
# The service principal is github-actions-<repo>-<purpose>: "terraform" for the infra repo,
# e.g. "bundle" for the standard-datasets repo. Run it once per environment the repo deploys
# from; the service principal and the pull_request policies are reused.
PURPOSE=terraform
POSITIONAL=()
while [ $# -gt 0 ]; do
  case "$1" in
    --grant-account-admin) GRANT_ACCOUNT_ADMIN=1 ;;
    --assign-workspace) ASSIGN_WORKSPACE=1 ;;
    --purpose) PURPOSE="${2:?--purpose needs a value}"; shift ;;
    *) POSITIONAL+=("$1") ;;
  esac
  shift
done
[[ "$PURPOSE" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "--purpose must be lower case (letters, digits, -)" >&2; exit 2; }
set -- "${POSITIONAL[@]+"${POSITIONAL[@]}"}"

REPO_SLUG="${1:-}"
# Not named DATABRICKS_HOST: the CLI reads that variable itself and it would collide with
# --profile on every account-level call below.
WORKSPACE_HOST="${2:-${DATABRICKS_WORKSPACE_HOST:-}}"
[ "$WORKSPACE_HOST" = "-" ] && WORKSPACE_HOST=""
ENVIRONMENT_NAME="${3:-production}"
ACCOUNT_PROFILE="${4:-${DATABRICKS_ACCOUNT_PROFILE:-ACCOUNT}}"

if [ -z "$REPO_SLUG" ]; then
  echo "Usage: setup-databricks-federation.sh <owner/repo> [workspace-host|-] [environment-name] [account-profile] [--grant-account-admin] [--assign-workspace] [--purpose NAME]" >&2
  exit 1
fi

if ! command -v databricks >/dev/null 2>&1; then
  echo "databricks CLI not installed -> run the setup-local-env skill first." >&2
  exit 1
fi

GH_ORG="${REPO_SLUG%%/*}"
REPO_NAME="${REPO_SLUG##*/}"
SP_DISPLAY_NAME="github-actions-${REPO_NAME}-${PURPOSE}"
ISSUER="https://token.actions.githubusercontent.com"

# GitHub's actual `sub` claim embeds immutable owner/repo IDs by default --
# e.g. "repo:my-org@12345/my-repo@67890:pull_request", not the plain
# "repo:my-org/my-repo:pull_request" older docs/examples show (same issue
# setup-oidc.sh works around for AWS). Confirmed live: Databricks' own
# TOKEN_SUBJECT_INVALID error echoes back the exact subject/audience a
# passing policy needs -- that's the most reliable way to get this right,
# more so than any doc, since GitHub/Databricks can both change these details.
if command -v gh >/dev/null 2>&1 && bash "$MANAGE_AUTH" check github >/dev/null 2>&1; then
  OWNER_ID="$(gh api "users/$GH_ORG" --jq .id 2>/dev/null || gh api "orgs/$GH_ORG" --jq .id 2>/dev/null || true)"
  REPO_ID="$(gh api "repos/$REPO_SLUG" --jq .id 2>/dev/null || true)"
fi

echo "== Checking account-level Databricks authentication (profile: $ACCOUNT_PROFILE) =="
env_require DATABRICKS_ACCOUNT_ID || { echo "-> set DATABRICKS_ACCOUNT_ID in .env (manage-auth)." >&2; exit 1; }
echo "(This must be an ACCOUNT ADMIN login, not just a workspace admin/user.)"
auth_ensure databricks

# The account-level (mws) provider requests an OIDC token audienced to the
# Databricks account ID itself, not a github.com/<org> URL -- confirmed live
# from a TOKEN_SUBJECT_INVALID error, which echoes back the exact
# subject/audience a passing policy needs. Trusting both audiences is
# defense in depth in case a plain (non-account-scoped) provider use ever
# requests the github.com/<org> form instead.
AUDIENCES_JSON="[\"https://github.com/${GH_ORG}\", \"${DATABRICKS_ACCOUNT_ID}\"]"

echo
echo "== Service principal: $SP_DISPLAY_NAME =="
EXISTING_SP="$(databricks account service-principals list --profile "$ACCOUNT_PROFILE" -o json 2>/dev/null \
  | python3 -c "
import json, sys
sps = json.load(sys.stdin) or []
for sp in sps:
    if sp.get('displayName') == '$SP_DISPLAY_NAME':
        print(json.dumps(sp))
        break
")"

if [ -n "$EXISTING_SP" ]; then
  SP_ID="$(echo "$EXISTING_SP" | python3 -c "import json,sys; print(json.load(sys.stdin)['id'])")"
  SP_APP_ID="$(echo "$EXISTING_SP" | python3 -c "import json,sys; print(json.load(sys.stdin)['applicationId'])")"
  echo "already exists -- reusing (id=$SP_ID, application_id=$SP_APP_ID)."
else
  CREATE_OUT="$(databricks account service-principals create --profile "$ACCOUNT_PROFILE" \
    --display-name "$SP_DISPLAY_NAME" -o json)"
  SP_ID="$(echo "$CREATE_OUT" | python3 -c "import json,sys; print(json.load(sys.stdin)['id'])")"
  SP_APP_ID="$(echo "$CREATE_OUT" | python3 -c "import json,sys; print(json.load(sys.stdin)['applicationId'])")"
  echo "created (id=$SP_ID, application_id=$SP_APP_ID)."
fi

echo
echo "== Account admin role =="
HAS_ADMIN="$(databricks account service-principals get "$SP_ID" --profile "$ACCOUNT_PROFILE" -o json 2>/dev/null \
  | python3 -c "
import json, sys
roles = json.load(sys.stdin).get('roles') or []
print('yes' if any(r.get('value') == 'account_admin' for r in roles) else 'no')
" 2>/dev/null || echo unknown)"
if [ "$HAS_ADMIN" = yes ]; then
  echo "'$SP_DISPLAY_NAME' already has account_admin."
elif [ "$GRANT_ACCOUNT_ADMIN" -eq 1 ]; then
  databricks account service-principals patch "$SP_ID" --profile "$ACCOUNT_PROFILE" --json '{
    "schemas": ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
    "Operations": [{"op": "add", "path": "roles", "value": [{"value": "account_admin"}]}]
  }' >/dev/null
  echo "granted account_admin to '$SP_DISPLAY_NAME'."
else
  echo "'$SP_DISPLAY_NAME' is NOT account admin (status: $HAS_ADMIN). CI cannot create workspaces,"
  echo "account groups or other account-level resources until it is. After the user confirms, re-run"
  echo "with --grant-account-admin (or grant it in Account Console > User management > Service"
  echo "principals > $SP_DISPLAY_NAME > Roles)."
fi

echo
echo "== Workspace access =="
if [ -z "$WORKSPACE_HOST" ]; then
  echo "No workspace yet -- skipped. CI's first workspace comes from Terraform: put this service"
  echo "principal's application ID ($SP_APP_ID) in that workspace's admin_service_principals"
  echo "(create-serverless-workspace), then connect CI to it (configure-github-oidc, last step)."
elif [ "$ASSIGN_WORKSPACE" -eq 0 ]; then
  echo "Not assigning: Terraform-managed workspaces grant CI access through admin_service_principals"
  echo "(application ID $SP_APP_ID). Pass --assign-workspace only for a workspace Terraform doesn't manage."
else
  # Resolve the numeric workspace ID from the account API (deployment_name is the host's first label).
  WS_DEPLOYMENT="${WORKSPACE_HOST#https://}"
  WS_DEPLOYMENT="${WS_DEPLOYMENT%%.*}"
  WORKSPACE_ID="$(databricks account workspaces list --profile "$ACCOUNT_PROFILE" -o json 2>/dev/null | python3 -c "
import json, sys
for w in json.load(sys.stdin) or []:
    if w.get('deployment_name') == sys.argv[1]:
        print(w.get('workspace_id', ''))
        break
" "$WS_DEPLOYMENT" 2>/dev/null || true)"
  if [ -z "$WORKSPACE_ID" ]; then
    echo "Warning: could not resolve a numeric workspace_id for $WORKSPACE_HOST from the account's workspace list." >&2
    echo "Skipping workspace assignment -- grant it manually: Account Console > Workspaces > "\
         "<workspace> > Permissions > add '$SP_DISPLAY_NAME'." >&2
  else
    databricks account workspace-assignment update "$WORKSPACE_ID" "$SP_ID" \
      --profile "$ACCOUNT_PROFILE" --json '{"permissions": ["USER"]}' >/dev/null
    echo "assigned '$SP_DISPLAY_NAME' to workspace $WORKSPACE_ID with USER permission."
  fi
fi

echo
echo "== Federation policies =="
existing_policy_subjects() {
  databricks account service-principal-federation-policy list "$SP_ID" --profile "$ACCOUNT_PROFILE" -o json 2>/dev/null \
    | python3 -c "
import json, sys
try:
    policies = json.load(sys.stdin) or []
except Exception:
    policies = []
for p in policies:
    oidc = p.get('oidcPolicy') or p.get('oidc_policy') or {}
    print(oidc.get('subject', ''))
"
}
CURRENT_SUBJECTS="$(existing_policy_subjects)"

create_policy() {
  local subject="$1" description="$2"
  if grep -qxF "$subject" <<<"$CURRENT_SUBJECTS"; then
    echo "policy for subject '$subject' already exists -- skipping."
    return
  fi
  databricks account service-principal-federation-policy create "$SP_ID" \
    --profile "$ACCOUNT_PROFILE" \
    --description "$description" \
    --json "{
      \"oidc_policy\": {
        \"issuer\": \"$ISSUER\",
        \"audiences\": $AUDIENCES_JSON,
        \"subject\": \"$subject\"
      }
    }" >/dev/null
  echo "created policy for subject '$subject'."
}

# Plain subject form (older docs/examples) -- kept for compatibility in case
# GitHub ever presents this form for some event type.
create_policy "repo:${REPO_SLUG}:pull_request" "GitHub Actions terraform-plan.yml (pull_request, plain subject)"
create_policy "repo:${REPO_SLUG}:environment:${ENVIRONMENT_NAME}" \
  "GitHub Actions terraform-apply.yml (environment: ${ENVIRONMENT_NAME}, plain subject)"

# Immutable-ID subject form -- what GitHub's tokens actually present today,
# confirmed live via Databricks' own TOKEN_SUBJECT_INVALID error message.
if [ -n "${OWNER_ID:-}" ] && [ -n "${REPO_ID:-}" ]; then
  SUB_PREFIX="repo:${GH_ORG}@${OWNER_ID}/${REPO_NAME}@${REPO_ID}"
  create_policy "${SUB_PREFIX}:pull_request" \
    "GitHub Actions terraform-plan.yml (pull_request, immutable-ID subject)"
  create_policy "${SUB_PREFIX}:environment:${ENVIRONMENT_NAME}" \
    "GitHub Actions terraform-apply.yml (environment: ${ENVIRONMENT_NAME}, immutable-ID subject)"
else
  echo "Warning: could not resolve owner/repo numeric IDs via gh -- only the plain subject form" >&2
  echo "was trusted. If GitHub presents immutable-ID subjects (the current default), auth will" >&2
  echo "fail with TOKEN_SUBJECT_INVALID; re-run this script once gh is authenticated." >&2
fi

echo
echo "== Repo variable: DATABRICKS_CLIENT_ID =="
if command -v gh >/dev/null 2>&1 && bash "$MANAGE_AUTH" check github >/dev/null 2>&1; then
  gh variable set DATABRICKS_CLIENT_ID --repo "$REPO_SLUG" --body "$SP_APP_ID"
  echo "set DATABRICKS_CLIENT_ID = $SP_APP_ID (not a secret -- an application ID, safe as a"
  echo "plain repo variable; it grants no access without a matching federation policy)."
else
  echo "gh not authenticated -> set this yourself: gh variable set DATABRICKS_CLIENT_ID --repo $REPO_SLUG --body $SP_APP_ID" >&2
fi

echo
echo "Done. No Databricks secret was created or stored anywhere -- GitHub's own OIDC token is"
echo "exchanged for a Databricks token at each workflow run, scoped to exactly the pull_request /"
echo "environment:${ENVIRONMENT_NAME} subjects just configured."
