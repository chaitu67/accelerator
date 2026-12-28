#!/usr/bin/env bash
# Deploy a standard dataset: its pipeline.py and job.yml in its folder of the standard-datasets
# repo, datasets/<domain>/<table>/, then a run and a status read-back.
#
#   deploy.sh job DOMAIN TABLE
#       Write pipeline.py and job.yml into datasets/<domain>/<table>/ from the datasets repo's
#       templates/dataset/ (once per dataset; never overwritten). Needs the folder's
#       contract.odcs.yaml (draft-data-contract).
#   deploy.sh personal
#       Validate and deploy the bundle to the `personal` target (your own copy, triggers paused).
#       The shared dev and prod targets deploy only from CI.
#   deploy.sh pr DOMAIN TABLE
#       Branch, commit the dataset's pipeline.py, job.yml and smoke/ fixtures, push, and open a
#       pull request. Merging it makes CI deploy dev. COMMIT_TRAILER / PR_FOOTER (optional) are
#       appended.
#   deploy.sh run ENV DOMAIN TABLE
#       Start the deployed shared job standard_<domain>_<table>_loader now (needs CAN_MANAGE_RUN
#       or workspace admin) and wait for it; prints the result.
#   deploy.sh status ENV DOMAIN [TABLE]
#       Read back what landed: the last load_log rows and each deployed table's row count (SQL
#       warehouse: DATABRICKS_WAREHOUSE_ID, else the first one), plus the landing, _archive and
#       _rejected folders.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Repo locations: scripts/lib/repos.sh (DATASETS_REPO_DIR / DATASETS_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/repos.sh
. "$ACCELERATOR_ROOT/scripts/lib/repos.sh"
# shellcheck source=../../../scripts/lib/auth.sh
. "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
PY="$ACCELERATOR_ROOT/.venv/bin/python"
[ -x "$PY" ] || PY=python3

die() { echo "Error: $*" >&2; exit 1; }
snake() { [[ "$1" =~ ^[a-z][a-z0-9]*(_[a-z0-9]+)*$ ]] || die "'$1' must be lower snake case"; }
dbx() { databricks --profile "$DATABRICKS_WORKSPACE_PROFILE" "$@"; }

need_repo() {
  datasets_resolve
  [ -f "$DATASETS_REPO/databricks.yml" ] || die "datasets repo not found at $DATASETS_REPO (run bootstrap-datasets-repo)"
}

dataset_dir() { echo "datasets/$1/$2"; }

cmd_job() {
  local domain="${1:-}" table="${2:-}" dir tpl contract source dataset
  snake "$domain"; snake "$table"
  need_repo
  dir="$(dataset_dir "$domain" "$table")"
  contract="$DATASETS_REPO/$dir/contract.odcs.yaml"
  tpl="$DATASETS_REPO/templates/dataset"
  [ -f "$contract" ] || die "no $dir/contract.odcs.yaml -- run draft-data-contract first"
  [ -f "$tpl/pipeline.py" ] && [ -f "$tpl/job.yml" ] || die "no templates/dataset/ in the datasets repo (re-run bootstrap-datasets-repo populate)"
  source="$("$PY" -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1]))["dataProduct"])' "$contract")"
  [[ "$table" == "${source}_"* ]] || die "table $table does not start with the contract's source ${source}_"
  dataset="${table#"${source}"_}"
  if [ -e "$DATASETS_REPO/$dir/pipeline.py" ]; then
    echo "kept     $dir/pipeline.py"
  else
    cp "$tpl/pipeline.py" "$DATASETS_REPO/$dir/pipeline.py"
    echo "created  $dir/pipeline.py (the shared entrypoint)"
  fi
  if [ -e "$DATASETS_REPO/$dir/job.yml" ]; then
    echo "kept     $dir/job.yml"
  else
    sed -e "s/{{domain}}/$domain/g" -e "s/{{table}}/$table/g" -e "s/{{source}}/$source/g" -e "s/{{dataset}}/$dataset/g" \
      "$tpl/job.yml" >"$DATASETS_REPO/$dir/job.yml"
    echo "created  $dir/job.yml (job standard_${domain}_${table}_loader, on /Volumes/<env>_$domain/landing/files/$source/$dataset/)"
  fi
  [ -d "$DATASETS_REPO/$dir/smoke" ] ||
    echo "next     add smoke fixtures: $dir/smoke/loaded/<file> (must load) and $dir/smoke/rejected/<file> (must be rejected)"
}

cmd_personal() {
  need_repo
  auth_init
  auth_ensure databricks
  (cd "$DATASETS_REPO" && DATABRICKS_CONFIG_PROFILE="$DATABRICKS_WORKSPACE_PROFILE" databricks bundle validate -t personal &&
    DATABRICKS_CONFIG_PROFILE="$DATABRICKS_WORKSPACE_PROFILE" databricks bundle deploy -t personal)
}

cmd_pr() {
  local domain="${1:-}" table="${2:-}" dir branch stash
  snake "$domain"; snake "$table"
  need_repo
  auth_init
  auth_ensure github
  dir="$(dataset_dir "$domain" "$table")"
  [ -f "$DATASETS_REPO/$dir/job.yml" ] || die "$dir/job.yml not found (run deploy.sh job $domain $table)"
  branch="deploy/$domain-$table"
  stash="$(mktemp -d)"
  # Carry the new files over to a fresh branch from origin/main; the contract is already there.
  (cd "$DATASETS_REPO/$dir" && cp -R pipeline.py job.yml "$stash/" && { [ ! -d smoke ] || cp -R smoke "$stash/"; })
  git -C "$DATASETS_REPO" fetch -q origin main
  rm -rf "${DATASETS_REPO:?}/$dir/pipeline.py" "${DATASETS_REPO:?}/$dir/job.yml" "${DATASETS_REPO:?}/$dir/smoke"
  git -C "$DATASETS_REPO" checkout -q -B "$branch" origin/main
  [ -f "$DATASETS_REPO/$dir/contract.odcs.yaml" ] || die "$dir/contract.odcs.yaml is not on main yet -- merge the contract PR first"
  cp -R "$stash"/. "$DATASETS_REPO/$dir/"
  rm -rf "$stash"
  git -C "$DATASETS_REPO" add "$dir"
  git -C "$DATASETS_REPO" diff --cached --quiet && die "nothing to commit in $dir"
  git -C "$DATASETS_REPO" commit -q -m "Deploy $domain.$table: pipeline and job${COMMIT_TRAILER:+

$COMMIT_TRAILER}"
  git -C "$DATASETS_REPO" push -q -u origin "$branch"
  (cd "$DATASETS_REPO" && gh pr create --title "Deploy $domain.$table" --body "Adds \`$dir/pipeline.py\` (the shared entrypoint) and \`$dir/job.yml\`: the serverless job \`standard_${domain}_${table}_loader\`, triggered when a file lands in this dataset's landing folder. It loads each file as \`$dir/contract.odcs.yaml\` says, and archives or rejects it. Smoke fixtures in \`$dir/smoke/\`, if any, are landed after every dev deploy.

Merging deploys it to dev (the \`deploy\` workflow), running as the CI service principal.${PR_FOOTER:+

$PR_FOOTER}")
}

job_id() {
  dbx jobs list --name "$1" -o json | "$PY" -c '
import json, sys
jobs = json.load(sys.stdin) or []
print(jobs[0]["job_id"] if jobs else "")'
}

cmd_run() {
  local env="${1:-}" domain="${2:-}" table="${3:-}" id name
  snake "$env"; snake "$domain"; snake "$table"
  auth_init
  auth_ensure databricks
  name="standard_${domain}_${table}_loader"
  id="$(job_id "$name")"
  [ -n "$id" ] || die "job $name not found -- merge the deploy PR so CI deploys it"
  echo "running job $id ($name) and waiting..."
  dbx jobs run-now "$id" --timeout 60m -o json | "$PY" -c '
import json, sys
r = json.load(sys.stdin)
s = r.get("state") or r.get("status") or {}
print("result:", s.get("result_state") or s.get("termination_details", {}).get("code"), "-", s.get("state_message", ""))
print("run:", r.get("run_page_url", ""))'
}

sql() {
  local wh="$1" stmt="$2"
  dbx api post /api/2.0/sql/statements --json "$("$PY" -c 'import json, sys; print(json.dumps({"warehouse_id": sys.argv[1], "statement": sys.argv[2], "wait_timeout": "50s"}))' "$wh" "$stmt")" |
    "$PY" -c '
import json, sys
r = json.load(sys.stdin)
st = r.get("status", {})
if st.get("state") != "SUCCEEDED":
    print("  ", st.get("state"), (st.get("error") or {}).get("message", "")[:300]); sys.exit(0)
cols = [c["name"] for c in r["manifest"]["schema"]["columns"]]
print("   " + " | ".join(cols))
for row in (r.get("result") or {}).get("data_array") or []:
    print("   " + " | ".join("" if v is None else str(v) for v in row))'
}

cmd_status() {
  local env="${1:-}" domain="${2:-}" only="${3:-}" wh c name root
  snake "$env"; snake "$domain"
  need_repo
  auth_init
  auth_ensure databricks
  wh="${DATABRICKS_WAREHOUSE_ID:-$(dbx warehouses list -o json | "$PY" -c 'import json, sys; w = json.load(sys.stdin) or []; print(w[0]["id"] if w else "")')}"
  [ -n "$wh" ] || die "no SQL warehouse found; set DATABRICKS_WAREHOUSE_ID"
  echo "== ${env}_${domain}.landing.load_log (last 10)"
  sql "$wh" "SELECT logged_at, dataset, status, rows, reason, split(file, '/')[size(split(file, '/')) - 1] AS file FROM ${env}_${domain}.landing.load_log ORDER BY logged_at DESC LIMIT 10"
  for c in "$DATASETS_REPO"/datasets/"$domain"/*/job.yml; do
    [ -f "$c" ] || continue
    name="$(basename "$(dirname "$c")")"
    [ -n "$only" ] && [ "$name" != "$only" ] && continue
    echo "== ${env}_${domain}.standard.$name"
    sql "$wh" "SELECT count(*) AS rows, max(_loaded_at) AS last_loaded FROM ${env}_${domain}.standard.$name"
  done
  root="dbfs:/Volumes/${env}_${domain}/landing/files"
  for d in "" _archive _rejected; do
    echo "== $root/$d"
    dbx fs ls "$root/$d" 2>/dev/null | sed 's/^/   /' || echo "   (none)"
  done
}

cmd="${1:-}"
shift || true
case "$cmd" in
  job) cmd_job "$@" ;;
  personal) cmd_personal ;;
  pr) cmd_pr "$@" ;;
  run) cmd_run "$@" ;;
  status) cmd_status "$@" ;;
  *) sed -n '2,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; [ -z "$cmd" ] || exit 2 ;;
esac
