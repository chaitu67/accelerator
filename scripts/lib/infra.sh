# shellcheck shell=bash
# Where the infrastructure ("infra") repo lives. Skill scripts source this instead of
# hardcoding a folder name:
#
#   . "$ACCELERATOR_ROOT/scripts/lib/infra.sh"
#   # now: INFRA_REPO = the infra repo checkout, INFRA_DIR = its Terraform root
#
# Resolution, first hit wins:
#   1. INFRA_REPO_DIR (shell or accelerator/.env): an absolute path, or a folder name next to
#      the accelerator checkout.
#   2. INFRA_REPO_URL (shell or .env): its repo name, next to the accelerator.
#   3. The first entry of .claude/skills/clone-sibling-repos/repos.txt: its repo name.
#   4. "databricks".
# The Terraform root is always <infra repo>/infrastructure.
#
# .env is loaded only if it exists and passes env.sh's checks; this file never fails because
# .env is missing, since scaffolding steps run before credentials exist.

_INFRA_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
. "$_INFRA_LIB_DIR/env.sh"

_infra_repo_name_from_url() {
  local n="${1##*/}"
  n="${n##*:}"
  echo "${n%.git}"
}

infra_resolve() {
  local root parent name="" first
  root="$(git -C "$_INFRA_LIB_DIR" rev-parse --show-toplevel)" || return 1
  parent="$(dirname "$root")"

  if [ -z "${INFRA_REPO_DIR:-}" ] && [ -z "${INFRA_REPO_URL:-}" ] && [ -f "${ACCELERATOR_ENV_FILE:-$root/.env}" ]; then
    load_env 2>/dev/null || true
  fi

  if [ -n "${INFRA_REPO_DIR:-}" ]; then
    case "$INFRA_REPO_DIR" in
      /*) INFRA_REPO="$INFRA_REPO_DIR" ;;
      *) INFRA_REPO="$parent/$INFRA_REPO_DIR" ;;
    esac
  else
    if [ -n "${INFRA_REPO_URL:-}" ]; then
      name="$(_infra_repo_name_from_url "$INFRA_REPO_URL")"
    else
      first="$(grep -vE '^[[:space:]]*(#|$)' "$root/.claude/skills/clone-sibling-repos/repos.txt" 2>/dev/null | head -1)"
      [ -n "$first" ] && name="$(_infra_repo_name_from_url "$first")"
    fi
    INFRA_REPO="$parent/${name:-databricks}"
  fi
  INFRA_DIR="$INFRA_REPO/infrastructure"
  export INFRA_REPO INFRA_DIR
}

infra_resolve
