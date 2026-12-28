# shellcheck shell=bash
# Consumer side of the auth framework (docs/auth-standard.md). Skill scripts that need a cloud
# or GitHub identity source this instead of reading profiles, tfvars or ~/.* config themselves:
#
#   . "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
#   auth_init || exit 1                      # load accelerator/.env
#   auth_ensure aws databricks || exit 1     # check; browser login via manage-auth if needed
#   auth_terraform_vars || exit 1            # profiles from .env -> terraform plan
#
# After auth_init the native variables a tool reads by itself are exported from .env
# (AWS_PROFILE / AWS_ACCESS_KEY_ID..., GH_TOKEN), so plain `aws` and `gh` calls just work.
# Databricks calls take a profile: use "$DATABRICKS_WORKSPACE_PROFILE" or
# "$DATABRICKS_ACCOUNT_PROFILE" (sso), never a hardcoded name.

_AUTH_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
. "$_AUTH_LIB_DIR/env.sh"
AUTH_ROOT="$(git -C "$_AUTH_LIB_DIR" rev-parse --show-toplevel)"
MANAGE_AUTH="$AUTH_ROOT/.claude/skills/manage-auth/auth.sh"

auth_init() {
  if ! load_env; then
    echo "-> run the manage-auth skill to create and fill accelerator/.env" >&2
    return 1
  fi
}

# auth_ensure PROVIDER...: each must pass `manage-auth check`; if not, try `manage-auth login`
# (browser for sso). Fails naming the provider.
auth_ensure() {
  local p
  for p in "$@"; do
    if bash "$MANAGE_AUTH" check "$p"; then
      continue
    fi
    echo "-> logging in to $p via manage-auth"
    if ! bash "$MANAGE_AUTH" login "$p"; then
      echo "$p is not authenticated -> run the manage-auth skill (bash $MANAGE_AUTH login $p)" >&2
      return 1
    fi
  done
}

# auth_check_account_id ID: the account ID in the infra repo must be the one .env logs in to.
auth_check_account_id() {
  local want="$1"
  [ -n "$want" ] || return 0
  if [ -n "${DATABRICKS_ACCOUNT_ID:-}" ] && [ "$DATABRICKS_ACCOUNT_ID" != "$want" ]; then
    echo "DATABRICKS_ACCOUNT_ID in .env differs from databricks_account_id in account.auto.tfvars." >&2
    echo "Point .env at the account this repo deploys to (bash $MANAGE_AUTH set DATABRICKS_ACCOUNT_ID <id>)." >&2
    return 1
  fi
}

_auth_no_space() {
  case "$2" in
    *[[:space:]]*)
      echo "$1 in .env contains whitespace; Terraform -var flags cannot carry it" >&2
      return 1
      ;;
  esac
}

# auth_terraform_vars: hands the .env auth choices to `terraform plan` as -var flags through
# TF_CLI_ARGS_plan. -var beats every tfvars file, so a stale profile in the gitignored
# terraform.tfvars can no longer win. `terraform apply tfplan` reuses the plan's values. Only
# non-secret values travel this way.
auth_terraform_vars() {
  local args=""
  case "${AWS_AUTH_METHOD:-sso}" in
    sso)
      env_require AWS_PROFILE || return 1
      _auth_no_space AWS_PROFILE "$AWS_PROFILE" || return 1
      args="-var=aws_profile=$AWS_PROFILE"
      ;;
    key)
      # Empty profile = the default credential chain, which reads AWS_ACCESS_KEY_ID/SECRET from
      # the environment (exported from .env).
      args="-var=aws_profile="
      ;;
  esac

  case "${DATABRICKS_AUTH_METHOD:-sso}" in
    sso)
      # No workspace yet: only the account provider is used, so pass no workspace vars.
      if [ -n "${DATABRICKS_WORKSPACE_HOST:-}" ]; then
        env_require DATABRICKS_WORKSPACE_PROFILE || return 1
        _auth_no_space DATABRICKS_WORKSPACE_PROFILE "$DATABRICKS_WORKSPACE_PROFILE" || return 1
        _auth_no_space DATABRICKS_WORKSPACE_HOST "$DATABRICKS_WORKSPACE_HOST" || return 1
        args="$args -var=databricks_profile=$DATABRICKS_WORKSPACE_PROFILE"
        args="$args -var=databricks_host=$DATABRICKS_WORKSPACE_HOST"
      fi
      if [ -n "${DATABRICKS_ACCOUNT_PROFILE:-}" ]; then
        _auth_no_space DATABRICKS_ACCOUNT_PROFILE "$DATABRICKS_ACCOUNT_PROFILE" || return 1
        args="$args -var=databricks_account_profile=$DATABRICKS_ACCOUNT_PROFILE"
      fi
      ;;
    key)
      echo "Local Terraform with DATABRICKS_AUTH_METHOD=key is not supported yet: the root" >&2
      echo "module's account provider has no client-secret input. Use sso for Databricks." >&2
      return 1
      ;;
  esac

  export TF_CLI_ARGS_plan="${TF_CLI_ARGS_plan:+$TF_CLI_ARGS_plan }$args"
  echo "terraform plan auth from .env: $args"
}
