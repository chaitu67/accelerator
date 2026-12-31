#!/usr/bin/env bash
# Read-only audit of everything needed to run terraform init/plan/apply
# against the infra repo's infrastructure/ Terraform project. Never installs,
# configures, or writes anything itself — only reports pass/fail and points
# at the skill/command that fixes each gap.
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"

FAIL=0
ok()   { echo "  [OK]   $1"; }
warn() { echo "  [WARN] $1"; }
bad()  { echo "  [MISSING] $1"; FAIL=1; }

echo "== 1. Infra repo ($(basename "$INFRA_REPO")) =="
if [ -d "$INFRA_REPO/.git" ]; then
  ok "found at $INFRA_REPO"
else
  bad "not found at $INFRA_REPO -> run the clone-sibling-repos skill"
fi

echo
echo "== 2. infrastructure/ Terraform scaffold =="
if [ -d "$INFRA_DIR" ]; then
  ok "found at $INFRA_DIR"
else
  bad "not found -> run the scaffold-infrastructure skill"
fi

echo
echo "== 3. CLI tools =="
for bin in terraform aws databricks; do
  if command -v "$bin" >/dev/null 2>&1; then
    ok "$bin: $(command -v "$bin")"
  else
    bad "$bin not on PATH -> run the setup-local-env skill"
  fi
done

if command -v terraform >/dev/null 2>&1; then
  TF_VERSION="$(terraform version | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' || true)"
  # Read the actual constraint from versions.tf rather than hardcoding it here
  # -- setup-remote-backend bumps this (1.5.0 -> 1.10.0) when it switches
  # the backend to S3-native locking, and this check should track that.
  REQ_VERSION="$(grep -oE 'required_version[[:space:]]*=[[:space:]]*">=\s*[0-9]+\.[0-9]+' "$INFRA_DIR/versions.tf" 2>/dev/null \
    | grep -oE '[0-9]+\.[0-9]+' || echo "1.5")"
  REQ_MAJOR="${REQ_VERSION%%.*}"
  REQ_MINOR="${REQ_VERSION#*.}"
  if [ -n "$TF_VERSION" ]; then
    TF_MAJOR="${TF_VERSION%%.*}"
    TF_MINOR="$(echo "$TF_VERSION" | cut -d. -f2)"
    if [ "$TF_MAJOR" -gt "$REQ_MAJOR" ] || { [ "$TF_MAJOR" -eq "$REQ_MAJOR" ] && [ "$TF_MINOR" -ge "$REQ_MINOR" ]; }; then
      ok "terraform version $TF_VERSION satisfies >= $REQ_VERSION.0 (versions.tf constraint)"
    else
      bad "terraform version $TF_VERSION is older than the >= $REQ_VERSION.0 required in versions.tf -> upgrade via 'brew upgrade terraform'"
    fi
  fi
fi

echo
echo "== 3b. Pinned versions (accelerator/tool-versions, what CI uses) =="
# Drift is a warning, not a failure: local plans still work on a newer or older tool, but a
# local result can differ from CI's. Java matters only for the datasets repo's Spark tests.
# shellcheck source=../../../scripts/lib/versions.sh
. "$ACCELERATOR_ROOT/scripts/lib/versions.sh"
version_report "" | while IFS= read -r line; do
  msg="$(echo "$line" | sed -E 's/^\[[A-Z]+\] +//')"
  case "$line" in
    "[OK]"*) ok "$msg" ;;
    *java*)  warn "$msg -> brew install --cask temurin@$(pin JAVA_VERSION) (local Spark tests skip without it)" ;;
    *)       warn "$msg -> run the setup-local-env skill" ;;
  esac
done

echo
echo "== 4. accelerator/.env =="
# All local auth comes from accelerator/.env (docs/auth-standard.md). Same loader every script uses.
# shellcheck source=../../../scripts/lib/env.sh
. "$ACCELERATOR_ROOT/scripts/lib/env.sh"
MANAGE_AUTH="$ACCELERATOR_ROOT/.claude/skills/manage-auth/auth.sh"
if ENV_ERR="$(load_env 2>&1 >/dev/null)" && [ -f "${ACCELERATOR_ENV_FILE:-$ACCELERATOR_ROOT/.env}" ]; then
  ok "loaded (gitignored, mode 600)"
  ENV_OK=1
else
  bad "${ENV_ERR:-.env not loadable} -> run the manage-auth skill"
  ENV_OK=0
fi

echo
echo "== 5. AWS and Databricks credentials (from .env) =="
if [ "$ENV_OK" -eq 1 ]; then
  for p in aws databricks; do
    if OUT="$(bash "$MANAGE_AUTH" check "$p" 2>&1)"; then
      ok "$p: $(echo "$OUT" | grep -vE '^==|^  ok$' | sed -E 's/^ +//' | paste -sd ';' - | sed 's/;/; /g')"
    else
      bad "$p not authenticated -> run the manage-auth skill (bash $MANAGE_AUTH login $p)"
      echo "$OUT" | grep -E 'warn|no SSO|missing|not authenticated|rejected' | sed 's/^/         /'
    fi
  done
else
  warn "skipping credential checks until .env loads"
fi

echo
echo "== 6. terraform.tfvars =="
if [ -f "$INFRA_DIR/terraform.tfvars" ]; then
  ok "found $INFRA_DIR/terraform.tfvars"
elif [ -d "$INFRA_DIR" ]; then
  ok "no terraform.tfvars (optional: auth profiles come from .env; set aws_region here only to override the default)"
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "All required prerequisites are in place."
else
  echo "One or more required prerequisites are missing (see [MISSING] above)."
fi
exit "$FAIL"
