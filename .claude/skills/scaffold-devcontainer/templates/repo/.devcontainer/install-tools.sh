#!/usr/bin/env bash
# Pinned tools for a dev container image (Ubuntu/Debian, amd64 or arm64), from the repo's
# tool-versions. Python packages are not installed here: they come from the hashed requirements
# lock. Run as root at image build; `--check` compares what is installed, as any user.
# The same file serves every repo's container; each passes the tools it needs.
#
#   install-tools.sh python java databricks socat   # install (Dockerfile)
#   install-tools.sh --check python java databricks # installed vs pinned (make doctor)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
VERSIONS="${TOOL_VERSIONS_FILE:-$HERE/tool-versions}"
[ -f "$VERSIONS" ] || VERSIONS="$HERE/../tool-versions"
[ -f "$VERSIONS" ] || { echo "tool-versions not found" >&2; exit 1; }
set -a
# shellcheck source=/dev/null
. "$VERSIONS"
set +a

ver() { grep -oE '[0-9]+(\.[0-9]+)*' | head -1; }
need() { [ -n "${!1:-}" ] || { echo "tool-versions has no $1" >&2; exit 1; }; }

if [ "${1:-}" = "--check" ]; then
  shift
  gap=0
  report() { # name want have
    if [ -z "$3" ]; then echo "  [MISSING] $1 (pinned $2)"; gap=1
    elif [ "$3" = "$2" ] || [ "${3#"$2".}" != "$3" ]; then echo "  [OK]      $1 $3 (pinned $2)"
    else echo "  [DRIFT]   $1 $3, pinned $2"; gap=1; fi
  }
  for tool in "$@"; do
    case "$tool" in
      python)     need PYTHON_VERSION; report python "$PYTHON_VERSION" "$(python3 --version 2>&1 | ver || true)" ;;
      java)       need JAVA_VERSION; report java "$JAVA_VERSION" "$(java -version 2>&1 | grep -oE 'version "[0-9.]+' | ver || true)" ;;
      databricks) need DATABRICKS_CLI_VERSION; report databricks "$DATABRICKS_CLI_VERSION" "$(databricks --version 2>/dev/null | ver || true)" ;;
      terraform)  need TERRAFORM_VERSION; report terraform "$TERRAFORM_VERSION" "$(terraform version 2>/dev/null | head -1 | ver || true)" ;;
      aws)        need AWS_CLI_VERSION; report aws "$AWS_CLI_VERSION" "$(aws --version 2>/dev/null | ver || true)" ;;
      *) echo "unknown tool: $tool" >&2; exit 2 ;;
    esac
  done
  exit "$gap"
fi

[ "$(id -u)" -eq 0 ] || { echo "install needs root (run it from the Dockerfile)" >&2; exit 1; }
ARCH="$(dpkg --print-architecture)" # amd64 | arm64
# shellcheck source=/dev/null
. /etc/os-release
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q --no-install-recommends ca-certificates curl unzip

# fetch_zip URL SUMS_URL: download a release zip and check it against the release's SHA256SUMS.
fetch_zip() {
  local tmp zip
  tmp="$(mktemp -d)" zip="$(basename "$1")"
  curl -fsSL -o "$tmp/$zip" "$1"
  curl -fsSL -o "$tmp/SHA256SUMS" "$2"
  (cd "$tmp" && grep " $zip\$" SHA256SUMS | sha256sum -c - >&2)
  echo "$tmp/$zip"
}

for tool in "$@"; do
  case "$tool" in
    python)
      # The distribution's Python, which must be the pinned minor version (Ubuntu 24.04: 3.12).
      need PYTHON_VERSION
      apt-get install -y -q --no-install-recommends python3 python3-venv
      have="$(python3 --version 2>&1 | ver)"
      [ "${have#"$PYTHON_VERSION"}" != "$have" ] ||
        { echo "python3 is $have, tool-versions pins $PYTHON_VERSION: change the base image" >&2; exit 1; }
      ;;
    java)
      # Eclipse Temurin, the JDK the GitHub runners use, from the Adoptium apt repository.
      need JAVA_VERSION
      install -d -m 0755 /etc/apt/keyrings
      curl -fsSL https://packages.adoptium.net/artifactory/api/gpg/key/public -o /etc/apt/keyrings/adoptium.asc
      echo "deb [signed-by=/etc/apt/keyrings/adoptium.asc] https://packages.adoptium.net/artifactory/deb $VERSION_CODENAME main" \
        > /etc/apt/sources.list.d/adoptium.list
      apt-get update -q
      apt-get install -y -q --no-install-recommends "temurin-$JAVA_VERSION-jre"
      ln -sfn "/usr/lib/jvm/temurin-$JAVA_VERSION-jre-$ARCH" /usr/lib/jvm/pinned-java
      ;;
    databricks)
      need DATABRICKS_CLI_VERSION
      v="$DATABRICKS_CLI_VERSION" base="https://github.com/databricks/cli/releases/download/v$DATABRICKS_CLI_VERSION"
      zip="$(fetch_zip "$base/databricks_cli_${v}_linux_$ARCH.zip" "$base/databricks_cli_${v}_SHA256SUMS")"
      unzip -q -o "$zip" databricks -d /usr/local/bin
      rm -rf "$(dirname "$zip")"
      ;;
    terraform)
      need TERRAFORM_VERSION
      v="$TERRAFORM_VERSION" base="https://releases.hashicorp.com/terraform/$TERRAFORM_VERSION"
      zip="$(fetch_zip "$base/terraform_${v}_linux_$ARCH.zip" "$base/terraform_${v}_SHA256SUMS")"
      unzip -q -o "$zip" terraform -d /usr/local/bin
      rm -rf "$(dirname "$zip")"
      ;;
    aws)
      # AWS CLI v2. AWS publishes no checksum file, only a PGP signature: it is checked against
      # the AWS CLI team's key kept next to this script (aws-cli.asc), and the key's fingerprint
      # against the one AWS documents.
      need AWS_CLI_VERSION
      [ -f "$HERE/aws-cli.asc" ] || { echo "aws-cli.asc missing next to $0" >&2; exit 1; }
      apt-get install -y -q --no-install-recommends gnupg
      case "$ARCH" in amd64) a=x86_64 ;; arm64) a=aarch64 ;; esac
      tmp="$(mktemp -d)" url="https://awscli.amazonaws.com/awscli-exe-linux-$a-$AWS_CLI_VERSION.zip"
      curl -fsSL -o "$tmp/aws.zip" "$url"
      curl -fsSL -o "$tmp/aws.zip.sig" "$url.sig"
      export GNUPGHOME="$tmp/gnupg"
      install -d -m 0700 "$GNUPGHOME"
      gpg -q --import "$HERE/aws-cli.asc"
      status="$(gpg --status-fd 1 --verify "$tmp/aws.zip.sig" "$tmp/aws.zip" 2>/dev/null || true)"
      grep -q '^\[GNUPG:\] VALIDSIG FB5DB77FD5C118B80511ADA8A6310ACC4672475C ' <<<"$status" ||
        { echo "AWS CLI signature check failed" >&2; exit 1; }
      unzip -q "$tmp/aws.zip" -d "$tmp"
      "$tmp/aws/install" --update >/dev/null
      unset GNUPGHOME
      rm -rf "$tmp"
      ;;
    socat)
      # Relays the Databricks OAuth callback during make login (databricks-login.sh).
      apt-get install -y -q --no-install-recommends socat
      ;;
    *) echo "unknown tool: $tool" >&2; exit 2 ;;
  esac
done
rm -rf /var/lib/apt/lists/*
