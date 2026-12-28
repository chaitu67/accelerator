#!/usr/bin/env bash
# Deploy a domain's contracts: its loader job in the standard-datasets bundle, then a run.
#
#   deploy.sh job DOMAIN
#       Write resources/<domain>.job.yml into the datasets repo from the template (once per
#       domain; never overwritten). Needs contracts/<domain>/ to hold at least one contract.
#   deploy.sh personal
#       Validate and deploy the bundle to the `personal` target (your own copy, triggers paused).
#       The shared dev and prod targets deploy only from CI.
#   deploy.sh pr DOMAIN
#       Branch, commit resources/<domain>.job.yml, push, and open a pull request. Merging it makes
#       CI deploy dev. COMMIT_TRAILER / PR_FOOTER (optional) are appended.
#   deploy.sh run ENV DOMAIN
#       Start the deployed shared job standard_<domain>_loader now (needs CAN_MANAGE_RUN or
#       workspace admin) and wait for it; prints the result.
#   deploy.sh status ENV DOMAIN [DATASET]
#       Read back what landed: the last load_log rows and, per contract, the table's row count
#       (SQL warehouse: DATABRICKS_WAREHOUSE_ID, else the first one), plus the landing,
#       _archive and _rejected folders.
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

cmd_job() {
  local domain="${1:-}" out
  snake "$domain"
  need_repo
  compgen -G "$DATASETS_REPO/contracts/$domain/*.odcs.yaml" >/dev/null ||
    die "no contract in contracts/$domain/ -- run draft-data-contract first"
  out="$DATASETS_REPO/resources/$domain.job.yml"
  if [ -e "$out" ]; then
    echo "kept     resources/$domain.job.yml (one job per domain; it loads every contract there)"
  else
    sed "s/__DOMAIN__/$domain/g" "$SKILL_DIR/templates/domain.job.yml" >"$out"
    echo "created  resources/$domain.job.yml (job standard_${domain}_loader)"
  fi
}

cmd_personal() {
  need_repo
  auth_init
  auth_ensure databricks
  (cd "$DATASETS_REPO" && DATABRICKS_CONFIG_PROFILE="$DATABRICKS_WORKSPACE_PROFILE" databricks bundle validate -t personal &&
    DATABRICKS_CONFIG_PROFILE="$DATABRICKS_WORKSPACE_PROFILE" databricks bundle deploy -t personal)
}

cmd_pr() {
  local domain="${1:-}" path branch tmp
  snake "$domain"
  need_repo
  auth_init
  auth_ensure github
  path="resources/$domain.job.yml"
  [ -f "$DATASETS_REPO/$path" ] || die "$path not found (run deploy.sh job $domain)"
  branch="deploy/$domain-loader"
  tmp="$(mktemp)"
  cp "$DATASETS_REPO/$path" "$tmp"
  git -C "$DATASETS_REPO" fetch -q origin main
  rm "$DATASETS_REPO/$path"
  git -C "$DATASETS_REPO" checkout -q -B "$branch" origin/main
  mkdir -p "$DATASETS_REPO/resources"
  mv "$tmp" "$DATASETS_REPO/$path"
  git -C "$DATASETS_REPO" add "$path"
  git -C "$DATASETS_REPO" diff --cached --quiet && die "nothing to commit for $path"
  git -C "$DATASETS_REPO" commit -q -m "Add the $domain loader job${COMMIT_TRAILER:+

$COMMIT_TRAILER}"
  git -C "$DATASETS_REPO" push -q -u origin "$branch"
  (cd "$DATASETS_REPO" && gh pr create --title "Loader job for the $domain domain" --body "Adds \`resources/$domain.job.yml\`: the serverless job \`standard_${domain}_loader\`, triggered when a file lands in \`/Volumes/<env>_$domain/landing/files/\`. It loads every contract in \`contracts/$domain/\`, one file at a time, and archives or rejects each file.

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
  local env="${1:-}" domain="${2:-}" id
  snake "$env"; snake "$domain"
  auth_init
  auth_ensure databricks
  id="$(job_id "standard_${domain}_loader")"
  [ -n "$id" ] || die "job standard_${domain}_loader not found -- merge the job PR so CI deploys it"
  echo "running job $id (standard_${domain}_loader) and waiting..."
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
  for c in "$DATASETS_REPO"/contracts/"$domain"/*.odcs.yaml; do
    name="$(basename "$c" .odcs.yaml)"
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
  *) sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; [ -z "$cmd" ] || exit 2 ;;
esac
