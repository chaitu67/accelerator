#!/usr/bin/env bash
# Writes the infra repo's tfvars entries for a domain's landing zone (docs/dataset-standard.md).
# Two phases, one resource type per PR:
#
#   setup.sh catalog <env> <domain> [--bucket NAME]
#       catalogs.auto.tfvars: catalog <env>_<domain> with schemas landing + standard and
#       landing = true. Bucket defaults to <env>-<domain>-uc-storage-<8 random hex>.
#   setup.sh volume <env> <domain>
#       volumes.auto.tfvars: EXTERNAL volume landing.files at s3://<catalog bucket>/landing.
#       Run after the catalog PR is applied.
#   setup.sh status <env> <domain>
#       Report what exists in the tfvars files.
#
# Never edits an existing entry: if the catalog exists without landing, it says what to add.
# Never runs terraform apply; submit the change with open-terraform-pr.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"

die() { echo "Error: $*" >&2; exit 1; }

cmd="${1:-}"
env_name="${2:-}"
domain="${3:-}"
shift 3 2>/dev/null || true
bucket=""
while [ $# -gt 0 ]; do
  case "$1" in
    --bucket) bucket="${2:?}"; shift 2 ;;
    *) die "unknown option $1" ;;
  esac
done

case "$cmd" in catalog | volume | status) ;; *) sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
[[ "$env_name" =~ ^(dev|stg|prod)$ ]] || die "env must be dev, stg or prod"
[[ "$domain" =~ ^[a-z][a-z0-9]*(_[a-z][a-z0-9]*)*$ ]] || die "domain must be lower snake case (e.g. sales)"
[ -f "$INFRA_DIR/catalogs.auto.tfvars" ] && [ -f "$INFRA_DIR/volumes.auto.tfvars" ] ||
  die "catalogs/volumes tfvars not found in $INFRA_DIR (run bootstrap-infra-repo or create-catalog/create-volume first)"

catalog="${env_name}_${domain}"
[ -n "$bucket" ] || bucket="${env_name}-${domain//_/-}-uc-storage-$(python3 -c 'import secrets; print(secrets.token_hex(4))')"
[[ "$bucket" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ && "$bucket" == *uc-storage* ]] ||
  die "bucket must be a valid S3 name containing 'uc-storage' (the CI role may only create those)"

# Edit a tfvars map file (catalogs = {...}) with Python: report, or add one entry.
python3 - "$cmd" "$INFRA_DIR" "$catalog" "$bucket" "$env_name" "$domain" <<'PY'
import re, sys
cmd, infra, catalog, bucket, env, domain = sys.argv[1:]
cat_file, vol_file = f"{infra}/catalogs.auto.tfvars", f"{infra}/volumes.auto.tfvars"
vol_key = f"{catalog}_landing_files"

def read(f):
    return open(f, encoding="utf-8").read()

def entry_block(text, key):
    m = re.search(r'^\s*"?%s"?\s*=\s*\{' % re.escape(key), text, re.M)
    if not m:
        return None
    depth, i = 0, m.end() - 1
    for j in range(i, len(text)):
        depth += {"{": 1, "}": -1}.get(text[j], 0)
        if depth == 0:
            return text[m.start():j + 1]
    return None

def add_entry(path, var, block):
    text = read(path)
    m = re.search(r'^%s\s*=\s*\{\s*\}\s*$' % var, text, re.M)
    if m:
        text = text[:m.start()] + f"{var} = {{\n{block}\n}}" + text[m.end():]
    else:
        end = text.rstrip().rfind("}")
        if end < 0:
            sys.exit(f"Error: cannot find the {var} map in {path}")
        text = text[:end].rstrip("\n") + "\n" + block + "\n" + text[end:]
    open(path, "w", encoding="utf-8").write(text if text.endswith("\n") else text + "\n")

cat_text, vol_text = read(cat_file), read(vol_file)
cat_block = entry_block(cat_text, catalog)
vol_block = entry_block(vol_text, vol_key)
cat_bucket = re.search(r'bucket_name\s*=\s*"([^"]+)"', cat_block).group(1) if cat_block else None
has_landing = bool(cat_block and re.search(r'landing\s*=\s*true', cat_block))
schemas_ok = bool(cat_block and re.search(r'"landing"', cat_block) and re.search(r'"standard"', cat_block))

if cmd == "status":
    print(f"catalog {catalog}: " + ("missing" if not cat_block else
          f"present (bucket {cat_bucket}, landing={'true' if has_landing else 'false'}, "
          f"schemas landing+standard={'yes' if schemas_ok else 'no'})"))
    print(f"volume  {catalog}.landing.files ({vol_key}): " + ("present" if vol_block else "missing"))
    sys.exit(0)

if cmd == "catalog":
    if cat_block:
        if has_landing and schemas_ok:
            print(f"catalog {catalog} already has landing + schemas -- nothing to do.")
        else:
            print(f"catalog {catalog} exists; add to its entry by hand (not edited automatically):")
            if not has_landing:
                print('  landing = true')
            if not schemas_ok:
                print('  schemas = [..., "landing", "standard"]')
            sys.exit(3)
        sys.exit(0)
    block = f'''  "{catalog}" = {{
    environment = "{env}"
    comment     = "{domain} domain ({env}): landing files and standard datasets"
    bucket_name = "{bucket}"
    schemas     = ["landing", "standard"]
    landing     = true
  }}'''
    add_entry(cat_file, "catalogs", block)
    print(f"added catalog {catalog} (bucket {bucket}) to catalogs.auto.tfvars")

if cmd == "volume":
    if not cat_block or not has_landing:
        sys.exit(f"Error: catalog {catalog} with landing = true must exist first (setup.sh catalog, then apply)")
    if vol_block:
        print(f"volume {vol_key} already present -- nothing to do.")
        sys.exit(0)
    block = f'''  "{vol_key}" = {{
    catalog          = "{catalog}"
    schema           = "landing"
    name             = "files"
    volume_type      = "EXTERNAL"
    storage_location = "s3://{cat_bucket}/landing"
    comment          = "Landing files for {catalog} standard datasets: <source>/<dataset>/"
  }}'''
    add_entry(vol_file, "volumes", block)
    print(f"added volume {catalog}.landing.files to volumes.auto.tfvars")
PY

if [ "$cmd" != status ] && command -v terraform >/dev/null; then
  terraform fmt "$INFRA_DIR/catalogs.auto.tfvars" "$INFRA_DIR/volumes.auto.tfvars" >/dev/null
fi
