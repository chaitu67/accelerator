# shellcheck shell=bash
# Databricks adapter, two scopes: the account console and one workspace.
# sso = OAuth user-to-machine: `databricks auth login` opens the browser and caches the token
# under the profile names from .env. key = workspace personal access token plus an account-level
# service principal (OAuth machine-to-machine), passed to the CLI per call, never written to
# ~/.databrickscfg.
#
# .env names avoid the variables the CLI/SDK read on its own (DATABRICKS_HOST, DATABRICKS_TOKEN,
# DATABRICKS_CLIENT_ID): exporting those globally would collide with --profile and with each
# other. Callers map them per call.

DATABRICKS_DEFAULT_ACCOUNT_HOST="https://accounts.cloud.databricks.com"

databricks_methods() { echo "sso key"; }

databricks_keys() {
  cat <<'EOF'
DATABRICKS_AUTH_METHOD config
DATABRICKS_ACCOUNT_HOST config
DATABRICKS_ACCOUNT_ID config
DATABRICKS_ACCOUNT_PROFILE config
DATABRICKS_WORKSPACE_HOST config
DATABRICKS_WORKSPACE_PROFILE config
DATABRICKS_WORKSPACE_TOKEN secret
DATABRICKS_ACCOUNT_CLIENT_ID secret
DATABRICKS_ACCOUNT_CLIENT_SECRET secret
EOF
}

databricks_secrets_for() {
  case "$1" in
    key) echo "DATABRICKS_WORKSPACE_TOKEN DATABRICKS_ACCOUNT_CLIENT_ID DATABRICKS_ACCOUNT_CLIENT_SECRET" ;;
  esac
}

# JSON helpers that print nothing (instead of a traceback) when the CLI call failed.
_json_username() { python3 -c 'import json,sys; print(json.load(sys.stdin).get("userName",""))' 2>/dev/null; }
_json_count() { python3 -c 'import json,sys; print(len(json.load(sys.stdin)))' 2>/dev/null; }

_dbx_account_host() { echo "${DATABRICKS_ACCOUNT_HOST:-$DATABRICKS_DEFAULT_ACCOUNT_HOST}"; }

# Strip every variable the CLI would pick up by itself, so only what we pass applies.
_dbx() {
  env -u DATABRICKS_HOST -u DATABRICKS_TOKEN -u DATABRICKS_CLIENT_ID -u DATABRICKS_CLIENT_SECRET \
    -u DATABRICKS_CONFIG_PROFILE -u DATABRICKS_AUTH_TYPE databricks "$@"
}

# A profile pointing at a different host than .env is the stale-profile trap: say so.
_dbx_profile_host_matches() {
  local profile="$1" want="$2" have
  have="$(_dbx auth profiles -o json 2>/dev/null | python3 -c '
import json, sys
name = sys.argv[1]
for p in json.load(sys.stdin).get("profiles", []):
    if p.get("name") == name:
        print(p.get("host", "").rstrip("/"))
' "$profile")"
  if [ -n "$have" ] && [ "$have" != "${want%/}" ]; then
    echo "  warn: profile $profile points at $have, .env says $want; run: bash auth.sh login databricks" >&2
    return 1
  fi
}

# Before the first workspace exists only the account is configured; at least one is required.
_dbx_need_target() {
  if [ -z "${DATABRICKS_WORKSPACE_HOST:-}" ] && [ -z "${DATABRICKS_ACCOUNT_ID:-}" ]; then
    echo "  set DATABRICKS_ACCOUNT_ID (and, once a workspace exists, DATABRICKS_WORKSPACE_HOST) in .env" >&2
    return 1
  fi
}

databricks_check() {
  local rc=0 user n
  _dbx_need_target || return 1
  if [ "$1" = sso ]; then
    if [ -z "${DATABRICKS_WORKSPACE_HOST:-}" ]; then
      echo "  workspace: none yet (DATABRICKS_WORKSPACE_HOST unset; fine before the first workspace)"
    else
      env_require DATABRICKS_WORKSPACE_PROFILE || return 1
      _dbx_profile_host_matches "$DATABRICKS_WORKSPACE_PROFILE" "$DATABRICKS_WORKSPACE_HOST" || rc=1
      if user="$(_dbx current-user me -p "$DATABRICKS_WORKSPACE_PROFILE" -o json 2>/dev/null |
        _json_username)" && [ -n "$user" ]; then
        echo "  workspace: $user @ $DATABRICKS_WORKSPACE_HOST (profile $DATABRICKS_WORKSPACE_PROFILE)"
      else
        echo "  workspace: not authenticated (profile $DATABRICKS_WORKSPACE_PROFILE)"
        rc=1
      fi
    fi
    if [ -n "${DATABRICKS_ACCOUNT_ID:-}" ]; then
      env_require DATABRICKS_ACCOUNT_PROFILE || return 1
      _dbx_profile_host_matches "$DATABRICKS_ACCOUNT_PROFILE" "$(_dbx_account_host)" || rc=1
      if n="$(_dbx account workspaces list -p "$DATABRICKS_ACCOUNT_PROFILE" -o json 2>/dev/null |
        _json_count)" && [ -n "$n" ]; then
        echo "  account:   $DATABRICKS_ACCOUNT_ID, $n workspace(s) visible (profile $DATABRICKS_ACCOUNT_PROFILE)"
      else
        echo "  account:   not authenticated (profile $DATABRICKS_ACCOUNT_PROFILE)"
        rc=1
      fi
    fi
  else
    if [ -z "${DATABRICKS_WORKSPACE_HOST:-}" ]; then
      echo "  workspace: none yet (DATABRICKS_WORKSPACE_HOST unset; fine before the first workspace)"
    else
      env_require DATABRICKS_WORKSPACE_TOKEN || return 1
      if user="$(DATABRICKS_HOST="$DATABRICKS_WORKSPACE_HOST" DATABRICKS_TOKEN="$DATABRICKS_WORKSPACE_TOKEN" \
        env -u DATABRICKS_CONFIG_PROFILE databricks current-user me -o json 2>/dev/null |
        _json_username)" && [ -n "$user" ]; then
        echo "  workspace: $user @ $DATABRICKS_WORKSPACE_HOST (token from .env)"
      else
        echo "  workspace: token rejected"
        rc=1
      fi
    fi
    if [ -n "${DATABRICKS_ACCOUNT_ID:-}" ]; then
      env_require DATABRICKS_ACCOUNT_CLIENT_ID DATABRICKS_ACCOUNT_CLIENT_SECRET || return 1
      if n="$(DATABRICKS_HOST="$(_dbx_account_host)" DATABRICKS_CLIENT_ID="$DATABRICKS_ACCOUNT_CLIENT_ID" \
        DATABRICKS_CLIENT_SECRET="$DATABRICKS_ACCOUNT_CLIENT_SECRET" \
        env -u DATABRICKS_CONFIG_PROFILE -u DATABRICKS_TOKEN databricks account workspaces list -o json 2>/dev/null |
        _json_count)" && [ -n "$n" ]; then
        echo "  account:   $DATABRICKS_ACCOUNT_ID, $n workspace(s) visible (service principal from .env)"
      else
        echo "  account:   service principal rejected"
        rc=1
      fi
    fi
  fi
  return "$rc"
}

databricks_login_sso() {
  _dbx_need_target || return 1
  if [ -n "${DATABRICKS_WORKSPACE_HOST:-}" ]; then
    env_require DATABRICKS_WORKSPACE_PROFILE || return 1
    echo "  opening the browser: workspace $DATABRICKS_WORKSPACE_HOST -> profile $DATABRICKS_WORKSPACE_PROFILE"
    _dbx auth login --host "$DATABRICKS_WORKSPACE_HOST" --profile "$DATABRICKS_WORKSPACE_PROFILE" || return 1
  fi
  if [ -n "${DATABRICKS_ACCOUNT_ID:-}" ]; then
    env_require DATABRICKS_ACCOUNT_PROFILE || return 1
    echo "  opening the browser: account $DATABRICKS_ACCOUNT_ID -> profile $DATABRICKS_ACCOUNT_PROFILE"
    _dbx auth login --host "$(_dbx_account_host)" --account-id "$DATABRICKS_ACCOUNT_ID" \
      --profile "$DATABRICKS_ACCOUNT_PROFILE" || return 1
  fi
}

databricks_login_key() {
  _dbx_need_target || return 1
  if [ -n "${DATABRICKS_WORKSPACE_HOST:-}" ]; then
    env_require DATABRICKS_WORKSPACE_TOKEN || return 1
  fi
  if [ -n "${DATABRICKS_ACCOUNT_ID:-}" ]; then
    env_require DATABRICKS_ACCOUNT_CLIENT_ID DATABRICKS_ACCOUNT_CLIENT_SECRET
  fi
}
