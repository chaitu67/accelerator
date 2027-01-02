# shellcheck shell=bash
# Pinned tool versions (accelerator/tool-versions) and how the installed tools compare.
#
#   . "$ACCELERATOR_ROOT/scripts/lib/versions.sh"
#   pin TERRAFORM_VERSION       # prints 1.17.3
#   installed_version terraform # prints what is on PATH, empty if missing
#   version_report              # one line per tool: OK / DRIFT / MISSING; returns 1 on any gap
#
# Read-only: nothing here installs or changes a tool.

_VERSIONS_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL_VERSIONS_FILE="${TOOL_VERSIONS_FILE:-$_VERSIONS_LIB_DIR/../../tool-versions}"

# pin KEY: the pinned value, or empty if the key is absent.
pin() {
  grep -E "^$1=" "$TOOL_VERSIONS_FILE" 2>/dev/null | head -1 | cut -d= -f2-
}

# installed_version TOOL: terraform | databricks | aws | python | java. Empty when not on PATH.
installed_version() {
  case "$1" in
    terraform)  command -v terraform >/dev/null 2>&1 && terraform version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' ;;
    databricks) command -v databricks >/dev/null 2>&1 && databricks --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 ;;
    aws)        command -v aws >/dev/null 2>&1 && aws --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 ;;
    python)     command -v "python$(pin PYTHON_VERSION)" >/dev/null 2>&1 && "python$(pin PYTHON_VERSION)" --version 2>&1 | grep -oE '[0-9]+\.[0-9]+' | head -1 ;;
    # `java -version` exits non-zero on macOS when only the /usr/bin/java stub exists.
    java)       java -version 2>&1 | grep -oE 'version "[0-9]+' | grep -oE '[0-9]+$' ;;
  esac
}

# version_matches TOOL INSTALLED PINNED: python and java pin major(.minor); the rest pin exactly.
version_matches() {
  case "$1" in
    java)   [ "$2" -ge "$3" ] 2>/dev/null ;;
    *)      [ "$2" = "$3" ] ;;
  esac
}

# version_report [PREFIX]: compare each pinned tool with what is installed.
version_report() {
  local prefix="${1-  }" gap=0 tool key want have
  for tool in terraform databricks aws python java; do
    case "$tool" in
      terraform)  key=TERRAFORM_VERSION ;;
      databricks) key=DATABRICKS_CLI_VERSION ;;
      aws)        key=AWS_CLI_VERSION ;;
      python)     key=PYTHON_VERSION ;;
      java)       key=JAVA_VERSION ;;
    esac
    want="$(pin "$key")"
    have="$(installed_version "$tool" || true)"
    if [ -z "$have" ]; then
      echo "${prefix}[MISSING] $tool: pinned $want, not installed"
      gap=1
    elif version_matches "$tool" "$have" "$want"; then
      echo "${prefix}[OK]      $tool $have (pinned $want)"
    else
      echo "${prefix}[DRIFT]   $tool $have, pinned $want"
      gap=1
    fi
  done
  return "$gap"
}
