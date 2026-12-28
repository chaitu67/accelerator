#!/usr/bin/env bash
# The plumbing for onboard-dataset: a local file or folder in, a deployed standard dataset out.
# The contract and the deployment themselves come from draft-data-contract/draft.sh and
# deploy-data-contract/deploy.sh; this script adds the steps around them.
#
#   onboard.sh inspect PATH
#       List the files a local file or folder holds (one dataset: every file is the same feed),
#       their format, and which one to profile. Fails on mixed formats or CSV headers.
#   onboard.sh preflight ENV DOMAIN
#       Check the logins, the datasets repo, and that /Volumes/<env>_<domain>/landing/files exists.
#   onboard.sh land PATH ENV DOMAIN SOURCE DATASET
#       Copy the file(s) into /Volumes/<env>_<domain>/landing/files/<source>/<dataset>/, i.e.
#       the domain's S3 landing prefix. Never overwrites a file already there.
#   onboard.sh smoke DOMAIN TABLE
#       Write smoke fixtures into datasets/<domain>/<table>/smoke/ from its contract: a file that
#       must be rejected, and (merge datasets only) a one-row fictional file that must load.
#   onboard.sh merge PR [--admin]
#       Wait for the PR's checks, then squash-merge it and delete the branch.
#   onboard.sh wait-deploy PR
#       Wait for the datasets repo's deploy workflow on the PR's merge commit; print the smoke
#       results. Fails if the deploy or the smoke test fails.
#   onboard.sh finish ENV DOMAIN TABLE
#       If the landed files are still waiting (a new trigger ignores files that were there
#       before it), start the job and wait; then print deploy.sh status for the table.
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
DEPLOY="$ACCELERATOR_ROOT/.claude/skills/deploy-data-contract/deploy.sh"

die() { echo "Error: $*" >&2; exit 1; }
snake() { [[ "$1" =~ ^[a-z][a-z0-9]*(_[a-z0-9]+)*$ ]] || die "'$1' must be lower snake case"; }
dbx() { databricks --profile "$DATABRICKS_WORKSPACE_PROFILE" "$@"; }

need_repo() {
  datasets_resolve
  [ -f "$DATASETS_REPO/databricks.yml" ] || die "datasets repo not found at $DATASETS_REPO (run bootstrap-datasets-repo)"
}

# Regular, non-hidden files: the path itself, or the top level of a folder, sorted.
files_of() {
  if [ -f "$1" ]; then
    echo "$1"
  elif [ -d "$1" ]; then
    find "$1" -maxdepth 1 -type f ! -name '.*' | sort
  else
    die "$1 is not a file or folder"
  fi
}

cmd_inspect() {
  local path="${1:-}"
  [ -n "$path" ] || die "usage: onboard.sh inspect PATH"
  files_of "$path" | "$PY" -c '
import os, sys
files = [l.strip() for l in sys.stdin if l.strip()]
if not files:
    sys.exit("Error: no files found")
fmt = {".csv": "csv", ".txt": "csv", ".tsv": "csv", ".json": "json", ".jsonl": "json", ".ndjson": "json", ".parquet": "parquet"}
formats = {os.path.splitext(f)[1].lower() for f in files}
kinds = {fmt.get(e) for e in formats}
if None in kinds:
    sys.exit(f"Error: unsupported file type(s): {sorted(e for e in formats if e not in fmt)} (csv, json, parquet)")
if len(kinds) > 1:
    sys.exit(f"Error: mixed formats {sorted(kinds)}: one dataset is one feed; split the folder")
kind = kinds.pop()
if kind == "csv":
    heads = {}
    for f in files:
        with open(f, encoding="utf-8", errors="replace") as h:
            heads.setdefault(h.readline().strip(), []).append(os.path.basename(f))
    if len(heads) > 1:
        sys.exit("Error: the CSV headers differ, so these are not one feed:\n" + "\n".join(f"  {v}: {k[:120]}" for k, v in heads.items()))
pick = max(files, key=os.path.getsize)  # most rows: the best type and key inference
print(f"format:  {kind}")
print(f"files:   {len(files)}")
for f in files:
    print(f"  {os.path.getsize(f):>12,} B  {f}")
print(f"profile: {pick}")
base = os.path.splitext(os.path.basename(pick))[0].lower()
import re
stem = re.sub(r"[^a-z0-9]+", "_", re.sub(r"[_-]?\d{4}[-_]?\d{2}[-_]?\d{2}.*$", "", base)).strip("_")
print(f"suggest: dataset={stem or base}")
'
}

cmd_preflight() {
  local env="${1:-}" domain="${2:-}"
  snake "$env"; snake "$domain"
  need_repo
  auth_init
  auth_ensure databricks github
  dbx volumes read "${env}_${domain}.landing.files" -o json >/dev/null 2>&1 ||
    die "no landing volume ${env}_${domain}.landing.files -- run setup-landing-zone for $domain first"
  echo "ok       landing volume ${env}_${domain}.landing.files"
  if [ -n "$(git -C "$DATASETS_REPO" status --porcelain)" ]; then
    die "the datasets repo at $DATASETS_REPO has uncommitted changes; commit or stash them first"
  fi
  echo "ok       datasets repo $DATASETS_REPO is clean"
}

cmd_land() {
  local path="${1:-}" env="${2:-}" domain="${3:-}" source="${4:-}" dataset="${5:-}" dest f n=0
  [ -n "$dataset" ] || die "usage: onboard.sh land PATH ENV DOMAIN SOURCE DATASET"
  snake "$env"; snake "$domain"; snake "$source"; snake "$dataset"
  auth_init
  auth_ensure databricks
  dest="dbfs:/Volumes/${env}_${domain}/landing/files/$source/$dataset"
  dbx fs mkdir "$dest" # cp does not create folders in a volume
  while IFS= read -r f; do
    dbx fs cp "$f" "$dest/$(basename "$f")" >/dev/null || die "could not copy $f (already there? names must be new)"
    echo "landed   $(basename "$f") -> $dest/"
    n=$((n + 1))
  done < <(files_of "$path")
  echo "$n file(s) landed in the $domain landing zone (S3)"
}

cmd_smoke() {
  local domain="${1:-}" table="${2:-}" dir
  snake "$domain"; snake "$table"
  need_repo
  dir="$DATASETS_REPO/datasets/$domain/$table"
  [ -f "$dir/contract.odcs.yaml" ] || die "no datasets/$domain/$table/contract.odcs.yaml"
  "$PY" - "$dir" <<'PYEOF'
import csv, io, json, os, sys
import yaml

d = sys.argv[1]
c = yaml.safe_load(open(os.path.join(d, "contract.odcs.yaml"), encoding="utf-8"))
cp = {i["property"]: i.get("value") for i in c.get("customProperties") or []}
fmt, load = cp["fileFormat"], cp["loadType"]
opts = cp.get("fileOptions") or {}
props = c["schema"][0]["properties"]

def src(p):
    for i in p.get("customProperties") or []:
        if i.get("property") == "sourceColumn":
            return i["value"]
    return p["name"]

def sentinel(p):
    t = p["physicalType"].lower()
    if t.startswith("decimal") or t in ("int", "bigint", "smallint", "tinyint", "double", "float"):
        return 0
    if t == "boolean":
        return False
    if t == "date":
        return "2026-01-01"
    if t.startswith("timestamp"):
        return "2026-01-01T00:00:00"
    if p.get("primaryKey"):
        return "SMOKE-0001"
    return "smoke@example.com" if "email" in p["name"] else "smoke"

good = {src(p): sentinel(p) for p in props}
typed = [p for p in props if p["physicalType"].lower() != "string"]
if typed:
    bad = dict(good)
    bad[src(typed[0])] = "not-a-" + typed[0]["physicalType"].split("(")[0].lower()
    bad_rows, why = [bad], f"{src(typed[0])} is not a {typed[0]['physicalType']}"
else:
    bad_rows, why = [], "the file has no rows"
cols = [src(p) for p in props]

def write(path, rows):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if fmt == "csv":
        buf = io.StringIO()
        w = csv.writer(buf, delimiter=str(opts.get("delimiter", ",")), lineterminator="\n")
        if str(opts.get("header", "true")).lower() != "false":
            w.writerow(cols)
        for r in rows:
            w.writerow(["true" if r[k] is True else "false" if r[k] is False else r[k] for k in cols])
        open(path + ".csv", "w", encoding="utf-8").write(buf.getvalue())
        return path + ".csv"
    if fmt == "json":
        open(path + ".json", "w", encoding="utf-8").write("".join(json.dumps(r) + "\n" for r in rows))
        return path + ".json"
    import duckdb  # parquet: written by DuckDB, all values as strings
    con = duckdb.connect()
    con.execute("CREATE TABLE t (" + ", ".join(f'"{k}" VARCHAR' for k in cols) + ")")
    for r in rows:
        con.execute("INSERT INTO t VALUES (" + ", ".join("?" for _ in cols) + ")", [None if r[k] is None else str(r[k]).lower() if isinstance(r[k], bool) else str(r[k]) for k in cols])
    con.execute(f"COPY t TO '{path}.parquet' (FORMAT parquet)")
    return path + ".parquet"

out = write(os.path.join(d, "smoke", "rejected", "smoke_bad"), bad_rows)
print(f"created  {os.path.relpath(out, d)} (must be rejected: {why})")
if load == "merge":
    out = write(os.path.join(d, "smoke", "loaded", "smoke_good"), [good])
    keys = [src(p) for p in props if p.get("primaryKey")]
    print(f"created  {os.path.relpath(out, d)} (must load: one fictional row, key {keys} = SMOKE-0001, rewritten in place each deploy)")
else:
    print(f"skipped  smoke/loaded/: loadType {load} would {'replace the whole dev table with' if load == 'full' else 'append'} the sentinel row on every deploy")
PYEOF
}

cmd_merge() {
  local pr="${1:-}" admin=()
  [ -n "$pr" ] || die "usage: onboard.sh merge PR [--admin]"
  [ "${2:-}" = "--admin" ] && admin=(--admin)
  need_repo
  auth_init
  auth_ensure github
  cd "$DATASETS_REPO"
  sleep 10
  gh pr checks "$pr" --watch --interval 15 --fail-fast >/dev/null || { gh pr checks "$pr" || true; die "checks failed on $pr"; }
  gh pr merge "$pr" --squash --delete-branch "${admin[@]}"
  git checkout -q main && git pull -q --ff-only
  echo "merged   $pr"
}

cmd_wait_deploy() {
  local pr="${1:-}" sha run=""
  [ -n "$pr" ] || die "usage: onboard.sh wait-deploy PR"
  need_repo
  auth_init
  auth_ensure github
  cd "$DATASETS_REPO"
  sha="$(gh pr view "$pr" --json mergeCommit --jq .mergeCommit.oid)"
  [ -n "$sha" ] || die "$pr is not merged"
  for _ in $(seq 1 30); do
    run="$(gh run list --workflow deploy --commit "$sha" --limit 1 --json databaseId --jq '.[0].databaseId // empty')"
    [ -n "$run" ] && break
    sleep 10
  done
  [ -n "$run" ] || die "no deploy workflow run for $sha"
  echo "deploy   run $run (watching; the smoke step can take a few minutes)"
  if gh run watch "$run" --interval 20 --exit-status >/dev/null; then
    gh run view "$run" --log | grep -E "Resources:|landed |PASS |FAIL |started |reason:" | sed 's/^.*Z //'
    echo "deploy   succeeded"
  else
    gh run view "$run" --log-failed | tail -40
    die "deploy run $run failed"
  fi
}

cmd_finish() {
  local env="${1:-}" domain="${2:-}" table="${3:-}" url ds waiting
  snake "$env"; snake "$domain"; snake "$table"
  need_repo
  auth_init
  auth_ensure databricks
  url="$(sed -n 's|^ *url: *||p' "$DATASETS_REPO/datasets/$domain/$table/job.yml" | head -n 1)"
  ds="${url#*/landing/files/}"
  waiting="$(dbx fs ls "dbfs:/Volumes/${env}_${domain}/landing/files/${ds%/}/" 2>/dev/null | grep -v '^smoke_' || true)"
  if [ -n "$waiting" ]; then
    echo "waiting  $(echo "$waiting" | wc -l | tr -d ' ') file(s) still in landing; starting the job"
    bash "$DEPLOY" run "$env" "$domain" "$table"
  else
    echo "ok       landing folder is empty: the files were processed"
  fi
  bash "$DEPLOY" status "$env" "$domain" "$table"
}

cmd="${1:-}"
shift || true
case "$cmd" in
  inspect) cmd_inspect "$@" ;;
  preflight) cmd_preflight "$@" ;;
  land) cmd_land "$@" ;;
  smoke) cmd_smoke "$@" ;;
  merge) cmd_merge "$@" ;;
  wait-deploy) cmd_wait_deploy "$@" ;;
  finish) cmd_finish "$@" ;;
  *) sed -n '2,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; [ -z "$cmd" ] || exit 2 ;;
esac
