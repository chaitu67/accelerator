#!/usr/bin/env bash
# New-user test, offline: what a first-time user gets from bootstrap-infra-repo, with no
# credentials, no .env and no cloud access. Runs in CI (skills.yml) and locally:
#
#   bash scripts/test_new_user.sh
#
# Checks: populate builds a Terraform project that validates; a second populate writes nothing;
# the CI scaffolds run; every accelerator template matches the new repo (0 drift, 0 skipped);
# a pattern 01 unit scaffolds and validates. Needs git, python3 and terraform (provider downloads
# need network access to the Terraform registry).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILLS="$ROOT/.claude/skills"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/new-user.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
REPO="$WORK/acme-data-platform"
FAILS=0

pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; FAILS=$((FAILS + 1)); }

# A brand-new user: an empty git repo, no .env, a made-up account ID.
mkdir -p "$REPO"
git -C "$REPO" init -q
export INFRA_REPO_DIR="$REPO"
export ACCELERATOR_ENV_FILE="$WORK/no-such.env"
export DATABRICKS_ACCOUNT_ID="00000000-0000-0000-0000-000000000000"
unset INFRA_REPO_URL

echo "== populate (first run)"
if bash "$SKILLS/bootstrap-infra-repo/bootstrap.sh" populate >"$WORK/populate1.log" 2>&1 &&
  grep -q "The configuration is valid" "$WORK/populate1.log"; then
  pass "populate builds a project that validates ($(grep -cE '^ +(created|appended) ' "$WORK/populate1.log") files written)"
else
  fail "populate"; cat "$WORK/populate1.log"
fi

echo "== populate (second run)"
if bash "$SKILLS/bootstrap-infra-repo/bootstrap.sh" populate --no-validate >"$WORK/populate2.log" 2>&1; then
  n="$(grep -cE '^ +(created|appended) |^Created |^Appended ' "$WORK/populate2.log" || true)"
  if [ "$n" -eq 0 ]; then pass "second populate writes nothing"; else fail "second populate wrote $n files"; cat "$WORK/populate2.log"; fi
else
  fail "second populate"; cat "$WORK/populate2.log"
fi

echo "== CI scaffolds"
if bash "$SKILLS/create-cicd-workflows/scaffold.sh" >"$WORK/cicd.log" 2>&1 &&
  bash "$SKILLS/scaffold-pr-security-scan/scaffold.sh" >>"$WORK/cicd.log" 2>&1; then
  missing=""
  for f in .github/workflows/terraform-plan.yml .github/workflows/terraform-apply.yml \
    .github/workflows/security-scan.yml .checkov.yaml; do
    [ -f "$REPO/$f" ] || missing="$missing $f"
  done
  if [ -z "$missing" ]; then pass "CI workflows scaffolded"; else fail "CI scaffolds missing:$missing"; fi
else
  fail "CI scaffolds"; cat "$WORK/cicd.log"
fi

echo "== expected files"
missing=""
for f in README.md docs/naming-conventions.md docs/organization/patterns.md \
  docs/organization/01-pattern/pattern-definition.md infrastructure/account.auto.tfvars \
  infrastructure/serverless_workspaces.auto.tfvars infrastructure/pattern01_units.auto.tfvars \
  infrastructure/modules/organization/01-pattern/main.tf infrastructure/scripts/add-pattern01-unit.sh; do
  [ -f "$REPO/$f" ] || missing="$missing $f"
done
if [ -z "$missing" ]; then pass "framework files present"; else fail "missing:$missing"; fi

echo "== template drift against the new repo"
if python3 "$ROOT/scripts/check_template_drift.py" --live "$REPO" >"$WORK/drift.log" 2>&1 &&
  grep -qE ' 0 drift, 0 skipped' "$WORK/drift.log"; then
  pass "$(tail -1 "$WORK/drift.log" | sed 's/ (live:.*//')"
else
  fail "drift"; cat "$WORK/drift.log"
fi

echo "== pattern 01 unit"
if (cd "$REPO/infrastructure" && bash scripts/add-pattern01-unit.sh acme_sales_dev >"$WORK/unit.log" 2>&1 &&
  terraform init -backend=false -input=false >>"$WORK/unit.log" 2>&1 &&
  terraform validate -no-color >>"$WORK/unit.log" 2>&1); then
  pass "a scaffolded pattern 01 unit validates"
else
  fail "pattern 01 unit"; cat "$WORK/unit.log"
fi

echo
if [ "$FAILS" -eq 0 ]; then echo "new-user test: all checks passed"; else echo "new-user test: $FAILS failed"; fi
exit "$FAILS"
