#!/usr/bin/env bash
# Turn a landed file into an ODCS contract PR in the standard-datasets repo.
#
#   draft.sh fetch ENV DOMAIN SOURCE DATASET [FILE]
#       List /Volumes/<env>_<domain>/landing/files/<source>/<dataset>/ and download FILE (default:
#       the newest) to a local scratch folder; prints the local path. Read-only: the file stays in
#       the landing folder for the loader. Uses the workspace profile from accelerator/.env.
#   draft.sh profile LOCAL_FILE FORMAT [key=value ...]
#       Profile the file offline (DuckDB) and print the profile JSON.
#   draft.sh write PROFILE.json ANSWERS.json [--force]
#       Write datasets/<domain>/<source>_<dataset>/contract.odcs.yaml into the datasets repo,
#       checked with that repo's own rules first (nothing is written if it fails).
#   draft.sh lint
#       Run the datasets repo's scripts/check_contracts.py over every dataset folder.
#   draft.sh pr DOMAIN TABLE
#       Branch, commit that contract, push, and open a pull request in the datasets repo.
#       COMMIT_TRAILER / PR_FOOTER (optional) are appended to the commit message / PR body.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Repo locations: scripts/lib/repos.sh (DATASETS_REPO_DIR / DATASETS_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/repos.sh
. "$ACCELERATOR_ROOT/scripts/lib/repos.sh"
PY="$ACCELERATOR_ROOT/.venv/bin/python"
[ -x "$PY" ] || PY=python3

die() { echo "Error: $*" >&2; exit 1; }
snake() { [[ "$1" =~ ^[a-z][a-z0-9]*(_[a-z0-9]+)*$ ]] || die "'$1' must be lower snake case"; }

cmd_fetch() {
  local env="${1:-}" domain="${2:-}" source="${3:-}" dataset="${4:-}" file="${5:-}" dir listing dest
  [ -n "$dataset" ] || die "usage: draft.sh fetch ENV DOMAIN SOURCE DATASET [FILE]"
  for v in "$env" "$domain" "$source" "$dataset"; do snake "$v"; done
  # shellcheck source=../../../scripts/lib/auth.sh
  . "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
  auth_init
  auth_ensure databricks
  dir="dbfs:/Volumes/${env}_${domain}/landing/files/${source}/${dataset}"
  listing="$(databricks --profile "$DATABRICKS_WORKSPACE_PROFILE" fs ls "$dir" -l -o json)" ||
    die "cannot list $dir (does the landing folder exist, and can you read the volume?)"
  if [ -z "$file" ]; then
    file="$("$PY" -c '
import json, sys
items = [i for i in json.load(sys.stdin) if not i.get("is_directory") and not i["name"].startswith((".", "_"))]
items.sort(key=lambda i: i.get("last_modified", 0))
print(items[-1]["name"] if items else "")' <<<"$listing")"
    [ -n "$file" ] || die "no file in $dir -- land one there first"
  fi
  dest="${TMPDIR:-/tmp}/draft-data-contract/${env}_${domain}/${source}/${dataset}"
  mkdir -p "$dest"
  databricks --profile "$DATABRICKS_WORKSPACE_PROFILE" fs cp "$dir/$file" "$dest/$file" --overwrite >/dev/null
  echo "$dest/$file"
}

cmd_profile() {
  local file="${1:-}" fmt="${2:-}" opts=() kv
  [ -f "$file" ] && [ -n "$fmt" ] || die "usage: draft.sh profile LOCAL_FILE FORMAT [key=value ...]"
  shift 2
  for kv in "$@"; do opts+=(--option "$kv"); done
  "$PY" "$SKILL_DIR/draft.py" profile "$file" --format "$fmt" "${opts[@]+"${opts[@]}"}"
}

cmd_write() {
  local profile="${1:-}" answers="${2:-}" out
  [ -f "$profile" ] && [ -f "$answers" ] || die "usage: draft.sh write PROFILE.json ANSWERS.json [--force]"
  shift 2
  datasets_resolve
  [ -f "$DATASETS_REPO/src/standard_ingest/contract.py" ] ||
    die "datasets repo not found at $DATASETS_REPO (run bootstrap-datasets-repo)"
  out="$("$PY" -c '
import json, sys
a = json.load(open(sys.argv[1]))
print("datasets/%s/%s_%s/contract.odcs.yaml" % (a["domain"], a["source"], a["dataset"]))' "$answers")"
  "$PY" "$SKILL_DIR/draft.py" write --profile "$profile" --answers "$answers" \
    --out "$DATASETS_REPO/$out" --rules "$DATASETS_REPO/src" "$@"
}

cmd_lint() {
  datasets_resolve
  "$PY" "$DATASETS_REPO/scripts/check_contracts.py"
}

cmd_pr() {
  local domain="${1:-}" name="${2:-}" path branch
  [ -n "$name" ] || die "usage: draft.sh pr DOMAIN TABLE"
  snake "$domain"; snake "$name"
  # shellcheck source=../../../scripts/lib/auth.sh
  . "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
  auth_init
  auth_ensure github
  datasets_resolve
  path="datasets/$domain/$name/contract.odcs.yaml"
  [ -f "$DATASETS_REPO/$path" ] || die "$path not found in $DATASETS_REPO (run draft.sh write)"
  branch="contract/$domain-$name"
  git -C "$DATASETS_REPO" fetch -q origin main
  git -C "$DATASETS_REPO" checkout -q -B "$branch" origin/main
  git -C "$DATASETS_REPO" add "$path"
  git -C "$DATASETS_REPO" diff --cached --quiet && die "nothing to commit for $path"
  git -C "$DATASETS_REPO" commit -q -m "Add data contract $domain/$name (draft)${COMMIT_TRAILER:+

$COMMIT_TRAILER}"
  git -C "$DATASETS_REPO" push -q -u origin "$branch"
  (cd "$DATASETS_REPO" && gh pr create --title "Data contract: $domain/$name" --body "Drafted by the accelerator's \`draft-data-contract\` from a landed file. Status \`draft\`; CI checks it against the published ODCS schema and \`docs/dataset-standard.md\`.

Nothing is deployed by this PR. \`deploy-data-contract\` adds the dataset's \`pipeline.py\` and \`job.yml\` to the same folder and deploys it.${PR_FOOTER:+

$PR_FOOTER}")
}

cmd="${1:-}"
shift || true
case "$cmd" in
  fetch) cmd_fetch "$@" ;;
  profile) cmd_profile "$@" ;;
  write) cmd_write "$@" ;;
  lint) cmd_lint ;;
  pr) cmd_pr "$@" ;;
  *) sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; [ -z "$cmd" ] || exit 2 ;;
esac
