#!/usr/bin/env bash
# Pinned tools for a dev container image (Ubuntu/Debian, amd64 or arm64), from the repo's
# tool-versions. Python packages are not installed here: they come from the hashed requirements
# lock. Run as root at image build; `--check` compares what is installed, as any user.
#
#   install-tools.sh python java databricks socat   # install (Dockerfile)
#   install-tools.sh --check                        # installed vs pinned (make doctor)
set -euo pipefail

VERSIONS="${TOOL_VERSIONS_FILE:-$(dirname "$0")/tool-versions}"
[ -f "$VERSIONS" ] || VERSIONS="$(dirname "$0")/../tool-versions"
[ -f "$VERSIONS" ] || { echo "tool-versions not found" >&2; exit 1; }
set -a
# shellcheck source=/dev/null
. "$VERSIONS"
set +a
: "${PYTHON_VERSION:?}" "${JAVA_VERSION:?}" "${DATABRICKS_CLI_VERSION:?}"

ver() { grep -oE '[0-9]+(\.[0-9]+)*' | head -1; }

if [ "${1:-}" = "--check" ]; then
  gap=0
  report() { # name want have
    if [ -z "$3" ]; then echo "  [MISSING] $1 (pinned $2)"; gap=1
    elif [ "${3#"$2"}" != "$3" ]; then echo "  [OK]      $1 $3 (pinned $2)"
    else echo "  [DRIFT]   $1 $3, pinned $2"; gap=1; fi
  }
  report python "$PYTHON_VERSION" "$(python3 --version 2>&1 | ver || true)"
  report java "$JAVA_VERSION" "$(java -version 2>&1 | grep -oE 'version "[0-9.]+' | ver || true)"
  report databricks "$DATABRICKS_CLI_VERSION" "$(databricks --version 2>/dev/null | ver || true)"
  exit "$gap"
fi

[ "$(id -u)" -eq 0 ] || { echo "install needs root (run it from the Dockerfile)" >&2; exit 1; }
ARCH="$(dpkg --print-architecture)" # amd64 | arm64
# shellcheck source=/dev/null
. /etc/os-release
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q --no-install-recommends ca-certificates curl unzip

for tool in "$@"; do
  case "$tool" in
    python)
      # The distribution's Python, which must be the pinned minor version (Ubuntu 24.04: 3.12).
      apt-get install -y -q --no-install-recommends python3 python3-venv
      have="$(python3 --version 2>&1 | ver)"
      [ "${have#"$PYTHON_VERSION"}" != "$have" ] ||
        { echo "python3 is $have, tool-versions pins $PYTHON_VERSION: change the base image" >&2; exit 1; }
      ;;
    java)
      # Eclipse Temurin, the JDK the GitHub runners use, from the Adoptium apt repository.
      install -d -m 0755 /etc/apt/keyrings
      curl -fsSL https://packages.adoptium.net/artifactory/api/gpg/key/public -o /etc/apt/keyrings/adoptium.asc
      echo "deb [signed-by=/etc/apt/keyrings/adoptium.asc] https://packages.adoptium.net/artifactory/deb $VERSION_CODENAME main" \
        > /etc/apt/sources.list.d/adoptium.list
      apt-get update -q
      apt-get install -y -q --no-install-recommends "temurin-$JAVA_VERSION-jre"
      ln -sfn "/usr/lib/jvm/temurin-$JAVA_VERSION-jre-$ARCH" /usr/lib/jvm/pinned-java
      ;;
    databricks)
      # Release zip, checked against the release's SHA256SUMS before it is unpacked.
      v="$DATABRICKS_CLI_VERSION" base="https://github.com/databricks/cli/releases/download/v$DATABRICKS_CLI_VERSION"
      zip="databricks_cli_${v}_linux_$ARCH.zip" tmp="$(mktemp -d)"
      curl -fsSL -o "$tmp/$zip" "$base/$zip"
      curl -fsSL -o "$tmp/SHA256SUMS" "$base/databricks_cli_${v}_SHA256SUMS"
      (cd "$tmp" && grep " $zip\$" SHA256SUMS | sha256sum -c -)
      unzip -q -o "$tmp/$zip" databricks -d /usr/local/bin
      rm -rf "$tmp"
      ;;
    socat)
      # Relays the Databricks OAuth callback into the container (databricks-login.sh).
      apt-get install -y -q --no-install-recommends socat
      ;;
    *) echo "unknown tool: $tool" >&2; exit 2 ;;
  esac
done
rm -rf /var/lib/apt/lists/*
