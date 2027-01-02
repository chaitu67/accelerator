#!/usr/bin/env bash
# Local dev containers for the repos the accelerator works on: templates/datasets/ for the
# standard-datasets repo, templates/repo/ for the infra repo (the infra repo's root, as in every
# skill's templates/repo/).
#
#   scaffold.sh datasets | infra
#       Offline and idempotent. Write .devcontainer/ and the Makefile (infra: also the Checkov
#       lock) into the resolved repo. Never overwrites an existing file.
#   scaffold.sh verify datasets | infra
#       Rebuild and recreate the container (Docker-compatible runtime + Dev Containers CLI), then
#       run `make doctor` and `make check` in it. Fails if a pinned tool drifted or a check
#       failed; for datasets also if any test was skipped (the local Spark tests must run).
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Repo locations: scripts/lib/repos.sh (DATASETS_REPO_DIR / DATASETS_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/repos.sh
. "$ACCELERATOR_ROOT/scripts/lib/repos.sh"

die() { echo "Error: $*" >&2; exit 1; }

copy_absent() {
  local src="$1" dst="$2" root="$3"
  if [ -e "$dst" ]; then
    echo "  kept     ${dst#"$root"/}"
  else
    mkdir -p "$(dirname "$dst")"
    cp -p "$src" "$dst"
    echo "  created  ${dst#"$root"/}"
  fi
}

scaffold_into() { # template dir, target repo
  local tpl="$1" repo="$2" f
  [ -d "$repo/.git" ] || die "$repo is not a git checkout (run its bootstrap or clone skill first)"
  [ -f "$repo/tool-versions" ] || die "$repo has no tool-versions (bootstrap copies it from the accelerator)"
  echo "== dev container -> $repo"
  while IFS= read -r f; do
    copy_absent "$tpl/$f" "$repo/$f" "$repo"
  done < <(cd "$tpl" && find . -type f | sed 's|^\./||' | sort)
  chmod +x "$repo"/.devcontainer/*.sh
}

cmd_datasets() {
  datasets_resolve
  [ -f "$DATASETS_REPO/requirements-dev.txt" ] ||
    die "$DATASETS_REPO has no requirements-dev.txt (the image installs Python packages only from it)"
  scaffold_into "$SKILL_DIR/templates/datasets" "$DATASETS_REPO"
}

cmd_infra() {
  infra_resolve
  scaffold_into "$SKILL_DIR/templates/repo" "$INFRA_REPO"
}

cmd_verify() {
  local repo
  case "${1:-}" in
    datasets) datasets_resolve; repo="$DATASETS_REPO" ;;
    infra)    infra_resolve; repo="$INFRA_REPO" ;;
    *) die "usage: scaffold.sh verify datasets | infra" ;;
  esac
  command -v devcontainer >/dev/null 2>&1 || die "Dev Containers CLI missing: brew install devcontainer"
  docker info >/dev/null 2>&1 || die "no container runtime answering: colima start --cpu 4 --memory 6"
  local log
  log="$(mktemp)"
  echo "== build and start (a first build downloads the tools and packages: several minutes)"
  # Recreate the container: `up` alone would reuse one built from older templates.
  devcontainer up --workspace-folder "$repo" --remove-existing-container >"$log" 2>&1 || { tail -40 "$log"; die "container did not start"; }
  echo "== make doctor"
  devcontainer exec --workspace-folder "$repo" make -s doctor || die "pinned tools drifted (see above)"
  echo "== make check"
  devcontainer exec --workspace-folder "$repo" make -s check 2>&1 | tee "$log"
  [ "${PIPESTATUS[0]}" -eq 0 ] || die "make check failed"
  if [ "$1" = datasets ]; then
    ! grep -qE '[0-9]+ skipped' "$log" || die "tests were skipped; every test, local Spark included, must run"
    grep -oE '[0-9]+ passed' "$log" | tail -1 | sed 's/^/== OK: /'
  else
    echo "== OK: fmt, validate and the security gate pass"
  fi
  rm -f "$log"
}

case "${1:-}" in
  datasets) shift; cmd_datasets "$@" ;;
  infra)    shift; cmd_infra "$@" ;;
  verify)   shift; cmd_verify "$@" ;;
  *) die "usage: scaffold.sh datasets | infra | verify datasets | verify infra" ;;
esac
