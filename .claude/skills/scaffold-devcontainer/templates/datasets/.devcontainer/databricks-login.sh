#!/usr/bin/env bash
# Databricks OAuth (U2M) login for this repo's dev container. Run it on the host, not in the
# container's terminal:
#
#   make login HOST=https://<workspace-host>               # workspace, profile DEFAULT
#   make login ACCOUNT_ID=<account-id> [PROFILE=ACCOUNT]   # account console, profile ACCOUNT
#
# The CLI's callback server listens on 127.0.0.1:8020, and the browser on the host calls
# localhost:8020. Dev containers publish no port: that would let only one run at a time. Instead
# this starts a short-lived container from the dev container's image that publishes host
# 127.0.0.1:8020 to its port 8021, where socat relays to the CLI's 127.0.0.1:8020. The token lands
# in the dbx-dev-databricks volume, which every repo's dev container mounts, so one login serves
# them all and survives rebuilds.
set -euo pipefail

host="${1:-}" account="${2:-}" profile="${3:-}"
if [ -n "$account" ]; then
  host="${host:-https://accounts.cloud.databricks.com}" profile="${profile:-ACCOUNT}"
fi
profile="${profile:-DEFAULT}"
[ -n "$host" ] || {
  echo "usage: make login HOST=https://<workspace-host> | make login ACCOUNT_ID=<account-id>" >&2
  exit 2
}

if [ "${DBX_LOGIN_RELAY:-}" = 1 ]; then
  # Inside the short-lived login container.
  socat TCP-LISTEN:8021,fork,reuseaddr TCP:127.0.0.1:8020 &
  relay=$!
  trap 'kill "$relay" 2>/dev/null || true' EXIT
  echo "Open the URL below in your browser on this computer; the callback returns here."
  if [ -n "$account" ]; then
    BROWSER="echo" databricks auth login --host "$host" --account-id "$account" --profile "$profile"
  else
    BROWSER="echo" databricks auth login --host "$host" --profile "$profile"
    databricks current-user me --profile "$profile" -o json | grep -E '"userName"'
  fi
  echo "Logged in: profile $profile ($host)"
  exit 0
fi

if [ -n "${DEV_CONTAINER:-}" ]; then
  echo "Run make login on the host, in the repo folder, not in the container's terminal:" >&2
  echo "it borrows host port 8020 only for the login, so every dev container can keep running." >&2
  exit 2
fi

root="$(cd "$(dirname "$0")/.." && pwd -P)"
command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 ||
  { echo "no container runtime answering (colima start)" >&2; exit 1; }
image="$(docker ps -a --filter "label=devcontainer.local_folder=$root" --format '{{.Image}}' | head -1)"
[ -n "$image" ] || { echo "build the dev container first: devcontainer up --workspace-folder ." >&2; exit 1; }
tty=""
[ -t 0 ] && tty="-t"
exec docker run --rm -i ${tty:+"$tty"} -p 127.0.0.1:8020:8021 \
  -e DBX_LOGIN_RELAY=1 -e DATABRICKS_CONFIG_FILE=/home/vscode/.databricks/databrickscfg \
  -v dbx-dev-databricks:/home/vscode/.databricks \
  -v "$root/.devcontainer/databricks-login.sh:/usr/local/bin/databricks-login:ro" \
  --user vscode --entrypoint bash "$image" /usr/local/bin/databricks-login "$host" "$account" "$profile"
