#!/usr/bin/env bash
# Bootstrap the standard-datasets repo (docs/dataset-standard.md).
#
#   bootstrap.sh create OWNER/NAME [--public]
#       Create the GitHub repo (private unless --public; reused if it exists), record it in
#       accelerator/.env as DATASETS_REPO_URL, and clone it next to the accelerator (or into
#       DATASETS_REPO_DIR when that is set).
#   bootstrap.sh populate [--owner LOGIN] [--no-test]
#       Offline and idempotent. Write the bundle, the generic loader, its tests, CI workflows and
#       the shared standards into the resolved datasets repo. Never overwrites an existing file.
#       CODEOWNERS names --owner (default: the owner in DATASETS_REPO_URL). Then compiles the
#       Python and runs the unit tests (needs pyyaml and pytest; --no-test skips them).
#   bootstrap.sh publish
#       First commit of a repo that has none, pushed to main, plus the "dev" GitHub environment
#       the deploy workflow uses (no reviewer; protected branches only). Later changes go
#       through pull requests.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
TPL="$SKILL_DIR/templates/datasets"
# Repo locations: scripts/lib/repos.sh (DATASETS_REPO_DIR / DATASETS_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/repos.sh
. "$ACCELERATOR_ROOT/scripts/lib/repos.sh"

die() { echo "Error: $*" >&2; exit 1; }

copy_absent() {
  local src="$1" dst="$2"
  if [ -e "$dst" ]; then
    echo "  kept     ${dst#"$DATASETS_REPO"/}"
  else
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    echo "  created  ${dst#"$DATASETS_REPO"/}"
  fi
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
      --description "Standard datasets: ODCS data contracts deployed with a Databricks Asset Bundle"
  fi

  url="https://github.com/$slug.git"
  "$MANAGE_AUTH" set DATASETS_REPO_URL "$url"
  export DATASETS_REPO_URL="$url"
  datasets_resolve
  if [ -d "$DATASETS_REPO/.git" ]; then
    echo "Checkout already present at $DATASETS_REPO."
  elif [ -e "$DATASETS_REPO" ]; then
    die "$DATASETS_REPO exists and is not a git checkout; move it or set DATASETS_REPO_DIR"
  else
    git clone "$url" "$DATASETS_REPO"
  fi
  echo
  echo "Datasets repo: $slug at $DATASETS_REPO. Next: bootstrap.sh populate"
}

cmd_populate() {
  local owner="" test=1 f
  while [ $# -gt 0 ]; do
    case "$1" in
      --owner) owner="${2:?}"; shift 2 ;;
      --no-test) test=0; shift ;;
      *) die "unknown option $1" ;;
    esac
  done
  datasets_resolve
  [ -d "$DATASETS_REPO" ] || die "datasets repo not found at $DATASETS_REPO (run bootstrap.sh create, or set DATASETS_REPO_DIR)"

  echo "== bundle, loader, tests, CI (templates/datasets)"
  while IFS= read -r f; do
    copy_absent "$TPL/$f" "$DATASETS_REPO/$f"
  done < <(cd "$TPL" && find . -type f ! -path '*/__pycache__/*' | sed 's|^\./||' | sort)

  echo "== shared standards"
  copy_absent "$ACCELERATOR_ROOT/docs/dataset-standard.md" "$DATASETS_REPO/docs/dataset-standard.md"
  copy_absent "$ACCELERATOR_ROOT/docs/naming-conventions.md" "$DATASETS_REPO/docs/naming-conventions.md"
  copy_absent "$ACCELERATOR_ROOT/tool-versions" "$DATASETS_REPO/tool-versions"

  # Local dev container + Makefile (scaffold-devcontainer owns the templates).
  bash "$ACCELERATOR_ROOT/.claude/skills/scaffold-devcontainer/scaffold.sh" datasets | sed 1d

  echo "== CODEOWNERS"
  if [ -e "$DATASETS_REPO/.github/CODEOWNERS" ]; then
    echo "  kept     .github/CODEOWNERS"
  else
    if [ -z "$owner" ] && [ -n "${DATASETS_REPO_URL:-}" ]; then
      owner="$(sed -E 's#^(https://github\.com/|git@github\.com:)##; s#/.*##' <<<"$DATASETS_REPO_URL")"
    fi
    mkdir -p "$DATASETS_REPO/.github"
    {
      echo "# Reviewers for every change. Add a line per domain as owners appear, e.g."
      echo "#   /datasets/sales/  @sales-data-owner"
      if [ -n "$owner" ]; then echo "*  @$owner"; else echo "# *  @<github-login>   (set this: bootstrap.sh populate --owner LOGIN)"; fi
    } >"$DATASETS_REPO/.github/CODEOWNERS"
    echo "  created  .github/CODEOWNERS${owner:+ (@$owner)}"
  fi

  if [ "$test" -eq 1 ]; then
    echo "== compile + unit tests"
    (cd "$DATASETS_REPO" && python3 -m compileall -q src scripts >/dev/null) || die "Python does not compile"
    if (cd "$DATASETS_REPO" && python3 -c "import yaml, pytest" 2>/dev/null); then
      (cd "$DATASETS_REPO" && python3 -m pytest -q -p no:cacheprovider) || die "unit tests failed"
    else
      echo "  pyyaml/pytest not installed here -- skipped (CI runs them on every pull request)"
    fi
    find "$DATASETS_REPO" -name __pycache__ -type d -prune -exec rm -rf {} +
  fi
  echo
  echo "Populated $DATASETS_REPO. Next: bootstrap.sh publish (first commit), then the CI identity."
}

cmd_publish() {
  local slug
  # shellcheck source=../../../scripts/lib/auth.sh
  . "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
  auth_init
  auth_ensure github
  datasets_resolve
  [ -d "$DATASETS_REPO/.git" ] || die "$DATASETS_REPO is not a git checkout"
  if git -C "$DATASETS_REPO" rev-parse -q --verify HEAD >/dev/null; then
    echo "$DATASETS_REPO already has commits -- submit changes through a pull request instead."
  else
    git -C "$DATASETS_REPO" checkout -q -b main 2>/dev/null || true
    git -C "$DATASETS_REPO" add -A
    if git -C "$DATASETS_REPO" diff --cached --name-only | grep -E '(^|/)(\.env|\.databricks/.*)$'; then
      die "refusing to commit the files above (local settings or bundle state)"
    fi
    git -C "$DATASETS_REPO" commit -q -m "Bootstrap standard-datasets repo from the accelerator"
    git -C "$DATASETS_REPO" push -u origin main
    echo "Published the first commit of $DATASETS_REPO to main."
  fi

  slug="$(git -C "$DATASETS_REPO" remote get-url origin | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##')"
  echo "== GitHub environment dev ($slug)"
  gh api -X PUT "repos/$slug/environments/dev" --input - >/dev/null <<'EOF'
{"deployment_branch_policy": {"protected_branches": true, "custom_branch_policies": false}}
EOF
  echo "  set (no reviewer; deployable from protected branches only)."
}

cmd="${1:-}"
shift || true
case "$cmd" in
  create) cmd_create "$@" ;;
  populate) cmd_populate "$@" ;;
  publish) cmd_publish "$@" ;;
  *) sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; [ -z "$cmd" ] || exit 2 ;;
esac
