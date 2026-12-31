#!/usr/bin/env bash
# Idempotent local environment setup for the accelerator repo.
# Safe to re-run any time: creates what's missing, leaves what's already there alone.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
VENV_DIR="$REPO_ROOT/.venv"
# shellcheck source=../../../scripts/lib/versions.sh
. "$REPO_ROOT/scripts/lib/versions.sh"
PY_PIN="$(pin PYTHON_VERSION)"

RECREATE_VENV=0
for arg in "$@"; do
  case "$arg" in
    --recreate-venv) RECREATE_VENV=1 ;;
    *) echo "unknown argument: $arg (only --recreate-venv)" >&2; exit 2 ;;
  esac
done

echo "== Python $PY_PIN =="
PYTHON_BIN="$(command -v "python$PY_PIN" || true)"
if [ -z "$PYTHON_BIN" ] && command -v brew >/dev/null 2>&1; then
  echo "python$PY_PIN: installing via brew (python@$PY_PIN)"
  brew install "python@$PY_PIN"
  PYTHON_BIN="$(command -v "python$PY_PIN" || true)"
fi
if [ -z "$PYTHON_BIN" ]; then
  echo "python$PY_PIN not found and Homebrew is missing: install Homebrew (https://brew.sh), then re-run." >&2
  exit 1
fi
echo "python$PY_PIN: $PYTHON_BIN"

echo
echo "== Python venv =="
if [ -d "$VENV_DIR" ]; then
  VENV_PY="$("$VENV_DIR/bin/python" -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2>/dev/null || echo broken)"
  if [ "$VENV_PY" != "$PY_PIN" ]; then
    if [ "$RECREATE_VENV" -eq 1 ]; then
      echo "recreating $VENV_DIR (was Python $VENV_PY, pinned $PY_PIN)"
      rm -rf "$VENV_DIR"
    else
      cat >&2 <<MSG
$VENV_DIR runs Python $VENV_PY, but tool-versions pins $PY_PIN.
It holds only packages from requirements.txt, so it is safe to rebuild. Re-run with:
  bash $SKILL_DIR/setup.sh --recreate-venv
MSG
      exit 1
    fi
  fi
fi
if [ ! -d "$VENV_DIR" ]; then
  "$PYTHON_BIN" -m venv "$VENV_DIR"
  echo "created $VENV_DIR"
else
  echo "reusing $VENV_DIR"
fi

"$VENV_DIR/bin/pip" install --upgrade pip --quiet
# requirements.txt is a hashed lock compiled from requirements.in: pip installs exactly it.
"$VENV_DIR/bin/pip" install --require-hashes -r "$SKILL_DIR/requirements.txt" --quiet
echo "python: $("$VENV_DIR/bin/python" --version)"
"$VENV_DIR/bin/pip" list --format=freeze

echo
echo "== CLI tools (Homebrew) =="
if ! command -v brew >/dev/null 2>&1; then
  cat <<'EOF'
Homebrew not found. This step installs Terraform, the AWS CLI, the Databricks CLI, and the GitHub CLI (gh)
via `brew`, and installing Homebrew itself needs sudo, so it isn't done automatically here.

Install it yourself first:
  https://brew.sh

Then re-run this skill to pick up the CLI tools. The Python venv above is already ready to use.
EOF
  exit 0
fi

# Add future CLI tools here: ensure_brew_tool <binary-name> <brew-formula> [tap]
ensure_brew_tool() {
  local binary="$1" formula="$2" tap="${3:-}"
  if command -v "$binary" >/dev/null 2>&1; then
    echo "$binary: already installed ($(command -v "$binary"))"
    return
  fi
  echo "$binary: installing via brew ($formula)"
  [ -n "$tap" ] && brew tap "$tap"
  brew install "$formula"
}

ensure_brew_tool terraform hashicorp/tap/terraform hashicorp/tap
ensure_brew_tool aws awscli
ensure_brew_tool databricks databricks/tap/databricks databricks/tap
ensure_brew_tool gh gh

echo
echo "== Pinned versions (tool-versions) =="
# Homebrew installs the latest release and cannot pin an arbitrary one, so drift is reported,
# not fixed: upgrade with the hint below, or use the dev container (exact pins) once it exists.
if version_report "  "; then
  echo
  echo "Local environment ready."
else
  cat <<'MSG'

Local environment ready, with version gaps above. CI uses the pinned versions, so a local result
can differ from CI until they match. To move a Homebrew tool to its latest release:
  brew upgrade hashicorp/tap/terraform databricks/tap/databricks
Java (needed only for the standard-datasets repo's local Spark tests): brew install --cask temurin@17
MSG
fi
