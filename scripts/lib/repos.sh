# shellcheck shell=bash
# Where the repos the accelerator works on live. Skill scripts source this (or infra.sh, which
# wraps it) instead of hardcoding a folder name:
#
#   . "$ACCELERATOR_ROOT/scripts/lib/repos.sh"
#   infra_resolve      # INFRA_REPO = the infra repo checkout, INFRA_DIR = its Terraform root
#   datasets_resolve   # DATASETS_REPO = the standard-datasets repo checkout
#
# Infra repo, first hit wins:
#   1. INFRA_REPO_DIR (shell or accelerator/.env): an absolute path, or a folder name next to
#      the accelerator checkout.
#   2. INFRA_REPO_URL (shell or .env): its repo name, next to the accelerator.
#   3. The first entry of .claude/skills/clone-sibling-repos/repos.txt: its repo name.
#   4. "databricks".
# The Terraform root is always <infra repo>/infrastructure.
#
# Standard-datasets repo (contracts + Asset Bundle), first hit wins:
#   1. DATASETS_REPO_DIR, as INFRA_REPO_DIR.
#   2. DATASETS_REPO_URL: its repo name, next to the accelerator.
#   3. "<infra repo name>-standard-datasets", next to the accelerator.
#
# .env is loaded only if it exists and passes env.sh's checks, and only when neither variable of
# that repo is already set; this file never fails because .env is missing, since scaffolding
# steps run before credentials exist.

_REPOS_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
. "$_REPOS_LIB_DIR/env.sh"

_repo_name_from_url() {
  local n="${1##*/}"
  n="${n##*:}"
  echo "${n%.git}"
}

# Load .env when the given variables are all unset and the file exists. Errors are ignored.
_repos_load_env_if_unset() {
  local root="$1" v
  shift
  for v in "$@"; do
    [ -n "${!v:-}" ] && return 0
  done
  if [ -f "${ACCELERATOR_ENV_FILE:-$root/.env}" ]; then
    load_env 2>/dev/null || true
  fi
}

# Absolute path for a *_REPO_DIR value: absolute as given, else next to the accelerator.
_repos_dir() {
  case "$1" in
    /*) echo "$1" ;;
    *) echo "$2/$1" ;;
  esac
}

_repos_root() {
  git -C "$_REPOS_LIB_DIR" rev-parse --show-toplevel
}

infra_resolve() {
  local root parent name="" first
  root="$(_repos_root)" || return 1
  parent="$(dirname "$root")"
  _repos_load_env_if_unset "$root" INFRA_REPO_DIR INFRA_REPO_URL

  if [ -n "${INFRA_REPO_DIR:-}" ]; then
    INFRA_REPO="$(_repos_dir "$INFRA_REPO_DIR" "$parent")"
  else
    if [ -n "${INFRA_REPO_URL:-}" ]; then
      name="$(_repo_name_from_url "$INFRA_REPO_URL")"
    else
      first="$(grep -vE '^[[:space:]]*(#|$)' "$root/.claude/skills/clone-sibling-repos/repos.txt" 2>/dev/null | head -1)"
      [ -n "$first" ] && name="$(_repo_name_from_url "$first")"
    fi
    INFRA_REPO="$parent/${name:-databricks}"
  fi
  INFRA_DIR="$INFRA_REPO/infrastructure"
  export INFRA_REPO INFRA_DIR
}

datasets_resolve() {
  local root parent
  root="$(_repos_root)" || return 1
  parent="$(dirname "$root")"
  _repos_load_env_if_unset "$root" DATASETS_REPO_DIR DATASETS_REPO_URL

  if [ -n "${DATASETS_REPO_DIR:-}" ]; then
    DATASETS_REPO="$(_repos_dir "$DATASETS_REPO_DIR" "$parent")"
  elif [ -n "${DATASETS_REPO_URL:-}" ]; then
    DATASETS_REPO="$parent/$(_repo_name_from_url "$DATASETS_REPO_URL")"
  else
    [ -n "${INFRA_REPO:-}" ] || infra_resolve
    DATASETS_REPO="$parent/$(basename "$INFRA_REPO")-standard-datasets"
  fi
  export DATASETS_REPO
}
