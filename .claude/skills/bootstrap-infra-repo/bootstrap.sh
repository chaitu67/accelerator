#!/usr/bin/env bash
# Bootstrap a new infra repo for the accelerator.
#
#   bootstrap.sh create OWNER/NAME [--public]
#       Create the GitHub repo (private unless --public; reused if it exists), record it in
#       accelerator/.env as INFRA_REPO_URL, and clone it next to the accelerator (or into
#       INFRA_REPO_DIR when that is set).
#   bootstrap.sh populate
#       Offline and idempotent. Write the Terraform project and the framework files into the
#       resolved infra repo: scaffold-infrastructure, every resource skill's implement.sh, the
#       shipped pattern 01, docs/naming-conventions.md, empty *.auto.tfvars. Never overwrites
#       an existing file. Then terraform fmt + init -backend=false + validate.
#       Needs DATABRICKS_ACCOUNT_ID (accelerator/.env or the shell) for account.auto.tfvars.
#       --no-validate skips the terraform checks.
#   bootstrap.sh publish
#       First commit of a repo that has none, pushed to main. Later changes go through
#       open-terraform-pr instead.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
SKILLS="$ACCELERATOR_ROOT/.claude/skills"
PATTERN_TPL="$SKILLS/build-pattern-module/templates"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"

die() { echo "Error: $*" >&2; exit 1; }

# Copy src to dst unless dst exists. Prints what it did.
copy_absent() {
  local src="$1" dst="$2"
  if [ -e "$dst" ]; then
    echo "  kept     ${dst#"$INFRA_REPO"/}"
  else
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    echo "  created  ${dst#"$INFRA_REPO"/}"
  fi
}

# Copy every file under dir src into dst, keeping relative paths, never overwriting.
copy_tree_absent() {
  local src="$1" dst="$2" f
  [ -d "$src" ] || return 0
  while IFS= read -r f; do
    copy_absent "$src/$f" "$dst/$f"
  done < <(cd "$src" && find . -type f | sed 's|^\./||' | sort)
}

cmd_create() {
  local slug="${1:-}" visibility="--private" url
  [ "${2:-}" = "--public" ] && visibility="--public"
  [[ "$slug" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || die "usage: bootstrap.sh create OWNER/NAME [--public]"
  # shellcheck source=../../../scripts/lib/auth.sh
  . "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
  auth_init
  auth_ensure github

  if gh repo view "$slug" >/dev/null 2>&1; then
    echo "GitHub repo $slug already exists -- reusing it."
  else
    gh repo create "$slug" "$visibility" \
      --description "Databricks infrastructure (Terraform), managed with the accelerator"
  fi

  url="https://github.com/$slug.git"
  "$MANAGE_AUTH" set INFRA_REPO_URL "$url"
  export INFRA_REPO_URL="$url"
  # An explicit INFRA_REPO_DIR (shell or .env) still decides where the checkout goes.
  infra_resolve
  if [ -d "$INFRA_REPO/.git" ]; then
    echo "Checkout already present at $INFRA_REPO."
  elif [ -e "$INFRA_REPO" ]; then
    die "$INFRA_REPO exists and is not a git checkout; move it or set INFRA_REPO_DIR"
  else
    git clone "$url" "$INFRA_REPO"
  fi
  echo
  echo "Infra repo: $slug at $INFRA_REPO. Next: bootstrap.sh populate"
}

write_tfvars_absent() {
  local file="$1" var="$2" skill="$3" dst="$INFRA_DIR/$1"
  if [ -e "$dst" ]; then
    echo "  kept     infrastructure/$file"
  else
    printf '# Entries for the %s skill: add one, then open a PR (open-terraform-pr).\n%s = {}\n' \
      "$skill" "$var" >"$dst"
    echo "  created  infrastructure/$file"
  fi
}

cmd_populate() {
  local validate=1 s name
  [ "${1:-}" = "--no-validate" ] && validate=0
  [ -d "$INFRA_REPO" ] || die "infra repo not found at $INFRA_REPO (run bootstrap.sh create, or clone-sibling-repos)"
  if [ -z "${DATABRICKS_ACCOUNT_ID:-}" ] && [ -f "${ACCELERATOR_ENV_FILE:-$ACCELERATOR_ROOT/.env}" ]; then
    load_env 2>/dev/null || true
  fi

  echo "== Terraform project"
  bash "$SKILLS/scaffold-infrastructure/init.sh"

  echo "== account.auto.tfvars"
  if [ -e "$INFRA_DIR/account.auto.tfvars" ]; then
    echo "  kept     infrastructure/account.auto.tfvars"
  else
    [[ "${DATABRICKS_ACCOUNT_ID:-}" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
      die "DATABRICKS_ACCOUNT_ID is not a UUID; set it with: manage-auth/auth.sh set DATABRICKS_ACCOUNT_ID <id>"
    printf '# Databricks account ID (not a secret). Shared by every account-level resource.\ndatabricks_account_id = "%s"\n' \
      "$DATABRICKS_ACCOUNT_ID" >"$INFRA_DIR/account.auto.tfvars"
    echo "  created  infrastructure/account.auto.tfvars"
  fi

  for s in create-workspace create-serverless-workspace create-catalog create-volume manage-catalog-access; do
    echo "== $s"
    bash "$SKILLS/$s/implement.sh" | sed 's/^/  /'
  done

  echo "== empty *.auto.tfvars"
  write_tfvars_absent workspaces.auto.tfvars workspaces create-workspace
  write_tfvars_absent serverless_workspaces.auto.tfvars serverless_workspaces create-serverless-workspace
  write_tfvars_absent catalogs.auto.tfvars catalogs create-catalog
  write_tfvars_absent volumes.auto.tfvars volumes create-volume
  write_tfvars_absent groups.auto.tfvars groups manage-catalog-access
  write_tfvars_absent catalog_access.auto.tfvars catalog_grants manage-catalog-access
  write_tfvars_absent entitlements.auto.tfvars service_principal_entitlements manage-catalog-access

  echo "== pattern 01 (build-pattern-module templates)"
  copy_tree_absent "$PATTERN_TPL/infrastructure" "$INFRA_DIR"
  copy_tree_absent "$PATTERN_TPL/repo" "$INFRA_REPO"
  copy_tree_absent "$PATTERN_TPL/seed" "$INFRA_REPO"
  for f in "$PATTERN_TPL"/append/*.tf; do
    s="$(basename "$f")"; s="${s%%.*}"
    while read -r name; do
      if grep -q "^variable \"$name\"\|^output \"$name\"" "$INFRA_DIR/$s.tf" 2>/dev/null; then
        echo "  kept     infrastructure/$s.tf :: $name"
      else
        { echo; cat "$f"; } >>"$INFRA_DIR/$s.tf"
        echo "  appended infrastructure/$s.tf :: $name"
      fi
    done < <(sed -nE 's/^(variable|output) "([A-Za-z0-9_]+)".*/\2/p' "$f")
  done
  chmod +x "$INFRA_DIR"/scripts/*.sh 2>/dev/null || true

  echo "== shared standards"
  copy_absent "$ACCELERATOR_ROOT/docs/naming-conventions.md" "$INFRA_REPO/docs/naming-conventions.md"
  copy_absent "$ACCELERATOR_ROOT/tool-versions" "$INFRA_REPO/tool-versions"
  # Local dev container, Makefile and Checkov lock (scaffold-devcontainer owns the templates).
  bash "$ACCELERATOR_ROOT/.claude/skills/scaffold-devcontainer/scaffold.sh" infra | sed 1d
  if [ ! -e "$INFRA_REPO/README.md" ]; then
    cat >"$INFRA_REPO/README.md" <<'EOF'
# Databricks infrastructure

Terraform for this Databricks account, scaffolded and managed by the accelerator's skills.

- `infrastructure/` is the Terraform root. Routine changes are entries in the committed
  `*.auto.tfvars` files; every change goes through a pull request.
- `docs/naming-conventions.md` and `docs/organization/` come from the accelerator, which keeps
  them in sync (its `check_template_drift.py`).
EOF
    echo "  created  README.md"
  fi

  if [ "$validate" -eq 1 ]; then
    command -v terraform >/dev/null || die "terraform not on PATH (run setup-local-env), or pass --no-validate"
    echo "== terraform validate"
    terraform -chdir="$INFRA_DIR" fmt -recursive >/dev/null
    terraform -chdir="$INFRA_DIR" init -backend=false -input=false >/dev/null
    terraform -chdir="$INFRA_DIR" validate
  fi
  echo
  echo "Populated $INFRA_REPO. Next: bootstrap.sh publish (first commit), then the CI/CD skills."
}

cmd_publish() {
  # shellcheck source=../../../scripts/lib/auth.sh
  . "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
  auth_init
  auth_ensure github
  [ -d "$INFRA_REPO/.git" ] || die "$INFRA_REPO is not a git checkout"
  if git -C "$INFRA_REPO" rev-parse -q --verify HEAD >/dev/null; then
    echo "$INFRA_REPO already has commits -- submit changes with open-terraform-pr instead."
    return 0
  fi
  git -C "$INFRA_REPO" checkout -q -b main 2>/dev/null || true
  git -C "$INFRA_REPO" add -A
  if git -C "$INFRA_REPO" diff --cached --name-only | grep -E '(^|/)(terraform\.tfvars|.*\.tfstate.*|\.env)$'; then
    die "refusing to commit the files above (local state or settings)"
  fi
  git -C "$INFRA_REPO" commit -q -m "Bootstrap infra repo from the accelerator"
  git -C "$INFRA_REPO" push -u origin main
  echo "Published the first commit of $INFRA_REPO to main."
}

cmd="${1:-}"
shift || true
case "$cmd" in
  create) cmd_create "$@" ;;
  populate) cmd_populate "$@" ;;
  publish) cmd_publish "$@" ;;
  *) sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; [ -z "$cmd" ] || exit 2 ;;
esac
