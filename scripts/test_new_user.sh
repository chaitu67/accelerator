#!/usr/bin/env bash
# New-user test, offline: what a first-time user gets from bootstrap-infra-repo, with no
# credentials, no .env and no cloud access. Runs in CI (skills.yml) and locally:
#
#   bash scripts/test_new_user.sh
#
# Checks: populate builds a Terraform project that validates; a second populate writes nothing;
# the CI scaffolds run; every accelerator template matches the new repo (0 drift, 0 skipped);
# a pattern 01 unit scaffolds and validates; bootstrap-datasets-repo populates a datasets repo whose
# unit tests pass and which matches its templates. Needs git, python3 (with pyyaml and pytest for
# the datasets tests) and terraform (provider downloads need network access to the registry).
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
unset INFRA_REPO_URL DATASETS_REPO_URL
DATASETS="$WORK/acme-data-platform-standard-datasets"
export DATASETS_REPO_DIR="$DATASETS"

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
for f in README.md docs/naming-conventions.md tool-versions docs/organization/patterns.md \
  docs/organization/01-pattern/pattern-definition.md infrastructure/account.auto.tfvars \
  infrastructure/serverless_workspaces.auto.tfvars infrastructure/pattern01_units.auto.tfvars \
  infrastructure/modules/organization/01-pattern/main.tf infrastructure/scripts/add-pattern01-unit.sh \
  .devcontainer/devcontainer.json .devcontainer/Dockerfile .devcontainer/install-tools.sh \
  .devcontainer/databricks-login.sh .devcontainer/aws-login.sh .devcontainer/aws-cli.asc \
  Makefile requirements-dev.txt; do
  [ -f "$REPO/$f" ] || missing="$missing $f"
done
if [ -z "$missing" ]; then pass "framework files present"; else fail "missing:$missing"; fi

echo "== datasets repo (bootstrap-datasets-repo populate)"
mkdir -p "$DATASETS"
git -C "$DATASETS" init -q
if bash "$SKILLS/bootstrap-datasets-repo/bootstrap.sh" populate --owner acme-data-team >"$WORK/ds1.log" 2>&1 &&
  grep -qE '[0-9]+ passed' "$WORK/ds1.log"; then
  pass "datasets repo populated, unit tests $(grep -oE '[0-9]+ passed' "$WORK/ds1.log")"
else
  fail "datasets populate"; cat "$WORK/ds1.log"
fi
if bash "$SKILLS/bootstrap-datasets-repo/bootstrap.sh" populate --no-test >"$WORK/ds2.log" 2>&1 &&
  ! grep -qE '^ +created ' "$WORK/ds2.log"; then
  pass "second datasets populate writes nothing"
else
  fail "second datasets populate"; cat "$WORK/ds2.log"
fi
for f in .devcontainer/devcontainer.json .devcontainer/Dockerfile .devcontainer/install-tools.sh \
  .devcontainer/databricks-login.sh Makefile; do
  [ -f "$DATASETS/$f" ] || missing_dc="${missing_dc:-} $f"
done
if [ -z "${missing_dc:-}" ]; then pass "datasets dev container scaffolded"; else fail "dev container files missing:$missing_dc"; fi

echo "== draft-data-contract: fixture CSV -> contract -> the datasets repo's lint and tests"
if bash "$SKILLS/draft-data-contract/draft.sh" profile "$SKILLS/draft-data-contract/fixtures/crm_customers.csv" csv >"$WORK/profile.json" 2>"$WORK/draft.log" &&
  bash "$SKILLS/draft-data-contract/draft.sh" write "$WORK/profile.json" "$SKILLS/draft-data-contract/answers.example.json" >>"$WORK/draft.log" 2>&1 &&
  bash "$SKILLS/draft-data-contract/draft.sh" lint >>"$WORK/draft.log" 2>&1 &&
  grep -q "PASS  sales/crm_customers$" "$WORK/draft.log" &&
  (cd "$DATASETS" && python3 -m pytest -q -p no:cacheprovider >>"$WORK/draft.log" 2>&1); then
  pass "contract drafted from the fixture passes the ODCS schema, the standard and the repo's tests"
else
  fail "draft-data-contract"; cat "$WORK/draft.log"
fi

echo "== deploy-data-contract: the dataset folder passes the repo's guards"
ds="datasets/sales/crm_customers"
if bash "$SKILLS/deploy-data-contract/deploy.sh" job sales crm_customers >"$WORK/job.log" 2>&1 &&
  grep -q "created  $ds/pipeline.py" "$WORK/job.log" && grep -q "created  $ds/job.yml" "$WORK/job.log" &&
  bash "$SKILLS/deploy-data-contract/deploy.sh" job sales crm_customers >>"$WORK/job.log" 2>&1 &&
  grep -q "kept     $ds/job.yml" "$WORK/job.log" &&
  (cd "$DATASETS" && python3 -m pytest -q -p no:cacheprovider tests/test_datasets.py >>"$WORK/job.log" 2>&1) &&
  (cd "$DATASETS" && python3 scripts/check_contracts.py >>"$WORK/job.log" 2>&1) &&
  (cd "$DATASETS" && bash scripts/smoke.sh dev >>"$WORK/job.log" 2>&1) &&
  grep -q "no smoke fixtures" "$WORK/job.log"; then
  pass "pipeline.py + job.yml generated once, kept on re-run; folder guards $(grep -oE '[0-9]+ passed' "$WORK/job.log" | tail -1); smoke with no fixtures is a no-op"
else
  fail "deploy-data-contract job"; cat "$WORK/job.log"
fi

echo "== onboard-dataset: inspect a local feed, and smoke fixtures that fit the contract"
mkdir -p "$WORK/feed"
cp "$SKILLS/draft-data-contract/fixtures/crm_customers.csv" "$WORK/feed/customers_2026-01-01.csv"
cp "$SKILLS/draft-data-contract/fixtures/crm_customers.csv" "$WORK/feed/customers_2026-01-02.csv"
printf 'other,header\n1,2\n' >"$WORK/mixed.csv"
if bash "$SKILLS/onboard-dataset/onboard.sh" inspect "$WORK/feed" >"$WORK/onboard.log" 2>&1 &&
  grep -q "files:   2" "$WORK/onboard.log" && grep -q "suggest: dataset=customers" "$WORK/onboard.log" &&
  cp "$WORK/mixed.csv" "$WORK/feed/" && ! bash "$SKILLS/onboard-dataset/onboard.sh" inspect "$WORK/feed" >>"$WORK/onboard.log" 2>&1 &&
  bash "$SKILLS/onboard-dataset/onboard.sh" smoke sales crm_customers >>"$WORK/onboard.log" 2>&1 &&
  (cd "$DATASETS" && python3 - "$ds" >>"$WORK/onboard.log" 2>&1 <<'PYEOF'
import csv, sys
sys.path.insert(0, "src")
from standard_ingest.contract import load, plan_columns, to_spec
spec = to_spec(load(f"{sys.argv[1]}/contract.odcs.yaml"), "dev")
for kind in ("loaded/smoke_good.csv", "rejected/smoke_bad.csv"):
    header = next(csv.reader(open(f"{sys.argv[1]}/smoke/{kind}")))
    assert plan_columns(spec, header).reject_reason is None, (kind, header)
print("smoke fixture headers match the contract")
PYEOF
  ) &&
  (cd "$DATASETS" && python3 -m pytest -q -p no:cacheprovider tests/test_datasets.py >>"$WORK/onboard.log" 2>&1); then
  pass "a folder of one feed inspects (and a mixed one is refused); smoke fixtures fit the contract and the folder guards"
else
  fail "onboard-dataset"; cat "$WORK/onboard.log"
fi
rm -rf "$DATASETS/datasets/sales"
find "$DATASETS" -name __pycache__ -type d -prune -exec rm -rf {} +

echo "== template drift against the new repos"
if python3 "$ROOT/scripts/check_template_drift.py" --live "$REPO" --datasets-live "$DATASETS" >"$WORK/drift.log" 2>&1 &&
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
