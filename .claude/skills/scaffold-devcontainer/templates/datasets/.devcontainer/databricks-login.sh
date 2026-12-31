#!/usr/bin/env bash
# Databricks OAuth (U2M) login from inside the dev container; the token lands in the
# dbx-dev-databricks volume, so it survives rebuilds and is shared by the repo's containers.
#
# The CLI's callback server listens on 127.0.0.1:8020 inside the container, but the browser runs
# on the host and calls localhost:8020 there. devcontainer.json publishes host 8020 to container
# 8021, and socat relays 8021 to 127.0.0.1:8020.
#
#   make login HOST=https://<workspace-host>
set -euo pipefail

host="${1:-${DATABRICKS_HOST:-}}"
[ -n "$host" ] || { echo "usage: make login HOST=https://<workspace-host>" >&2; exit 2; }
profile="${DATABRICKS_CONFIG_PROFILE:-DEFAULT}"

socat TCP-LISTEN:8021,fork,reuseaddr TCP:127.0.0.1:8020 &
relay=$!
trap 'kill "$relay" 2>/dev/null || true' EXIT

echo "Open the URL the CLI prints in your browser on this computer; the callback returns here."
BROWSER="echo" databricks auth login --host "$host" --profile "$profile"
databricks current-user me --profile "$profile" -o json | grep -E '"userName"'
