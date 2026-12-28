#!/usr/bin/env bash
# Single entry point for local authentication. Reads accelerator/.env through scripts/lib/env.sh,
# then hands each provider to its adapter in providers/<name>.sh.
#
#   auth.sh check  [provider...]   who am I, per provider (default: every active provider)
#   auth.sh login  [provider...]   log in with each provider's method (browser for sso)
#   auth.sh status [provider...]   which .env keys are set; secrets show only set/unset
#   auth.sh set KEY VALUE          write a config key into .env (refuses secret keys)
#   auth.sh providers              list adapters and their methods
#   auth.sh example-check          every adapter key is documented in .env.example (no .env needed)
#
# A provider is active when <NAME>_AUTH_METHOD is set in .env. Its methods are listed in
# preference order by <name>_methods; sso comes first wherever the tool offers it.
# Never prints a secret value. See docs/auth-standard.md for the adapter contract.
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
PROVIDER_DIR="$SKILL_DIR/providers"
ENV_FILE="${ACCELERATOR_ENV_FILE:-$ROOT/.env}"
# shellcheck source=../../../scripts/lib/env.sh
. "$ROOT/scripts/lib/env.sh"

# Settings that are not a provider's but live in .env too: where the infra repo is
# (scripts/lib/infra.sh reads them). Same "KEY kind" format as an adapter's keys.
config_keys() {
  cat <<'KEYS'
INFRA_REPO_URL config
INFRA_REPO_DIR config
DATASETS_REPO_URL config
DATASETS_REPO_DIR config
KEYS
}

upper() { printf '%s' "$1" | tr '[:lower:]-' '[:upper:]_'; }

all_providers() {
  local f
  for f in "$PROVIDER_DIR"/*.sh; do
    f="$(basename "$f" .sh)"
    case "$f" in _*) continue ;; esac
    echo "$f"
  done
}

load_provider() {
  local p="$1"
  if [ ! -f "$PROVIDER_DIR/$p.sh" ]; then
    echo "auth: no adapter for '$p' (have: $(all_providers | tr '\n' ' '))" >&2
    return 1
  fi
  # shellcheck source=/dev/null
  . "$PROVIDER_DIR/$p.sh"
}

active_providers() {
  local p var
  for p in $(all_providers); do
    var="$(upper "$p")_AUTH_METHOD"
    [ -n "${!var:-}" ] && echo "$p"
  done
}

# The method in .env, validated against the adapter's list; the preferred one if unset.
method_for() {
  local p="$1" var m methods
  var="$(upper "$p")_AUTH_METHOD"
  methods="$("${p}_methods")"
  m="${!var:-}"
  if [ -z "$m" ]; then
    m="${methods%% *}"
  fi
  case " $methods " in
    *" $m "*) echo "$m" ;;
    *)
      echo "auth: $var=$m is not one of: $methods" >&2
      return 1
      ;;
  esac
}

# Secrets filled in for a method that does not use them are a mistake: say which, by name.
warn_unused_secrets() {
  local p="$1" m="$2" key kind used
  used=" $("${p}_secrets_for" "$m") "
  while read -r key kind; do
    [ "$kind" = secret ] || continue
    if [ -n "${!key:-}" ] && [[ "$used" != *" $key "* ]]; then
      echo "  warn: $key is set but $(upper "$p")_AUTH_METHOD=$m does not use it; leave it blank" >&2
    fi
  done < <("${p}_keys")
}

targets() {
  if [ "$#" -gt 0 ]; then
    printf '%s\n' "$@"
  else
    local a
    a="$(active_providers)"
    if [ -z "$a" ]; then
      echo "auth: no provider is active: set <NAME>_AUTH_METHOD in $ENV_FILE" >&2
      return 1
    fi
    echo "$a"
  fi
}

cmd_check() {
  local p m rc=0 list
  list="$(targets "$@")" || return 1
  for p in $list; do
    load_provider "$p" || { rc=1; continue; }
    m="$(method_for "$p")" || { rc=1; continue; }
    echo "== $p ($m) =="
    warn_unused_secrets "$p" "$m"
    if "${p}_check" "$m"; then
      echo "  ok"
    else
      echo "  NOT AUTHENTICATED -> bash $SKILL_DIR/auth.sh login $p"
      rc=1
    fi
  done
  return "$rc"
}

cmd_login() {
  local p m rc=0 list
  list="$(targets "$@")" || return 1
  for p in $list; do
    load_provider "$p" || { rc=1; continue; }
    m="$(method_for "$p")" || { rc=1; continue; }
    echo "== $p ($m) =="
    warn_unused_secrets "$p" "$m"
    if "${p}_check" "$m" >/dev/null 2>&1; then
      "${p}_check" "$m"
      echo "  already authenticated"
      continue
    fi
    if "${p}_login_${m}" && "${p}_check" "$m"; then
      echo "  ok"
    else
      echo "  login failed for $p" >&2
      rc=1
    fi
  done
  return "$rc"
}

cmd_status() {
  local p key kind list
  if [ "$#" -gt 0 ]; then
    list="$*"
  else
    list="$(all_providers)"
    echo "== repos (scripts/lib/repos.sh) =="
    while read -r key kind; do
      printf '  %-36s %s\n' "$key" "${!key:-(unset)}"
    done < <(config_keys)
  fi
  for p in $list; do
    load_provider "$p" || continue
    echo "== $p =="
    while read -r key kind; do
      if [ -z "${!key:-}" ]; then
        printf '  %-36s %s\n' "$key" "(unset)"
      elif [ "$kind" = secret ]; then
        printf '  %-36s %s\n' "$key" "(set)"
      else
        printf '  %-36s %s\n' "$key" "${!key}"
      fi
    done < <("${p}_keys")
  done
}

cmd_set() {
  local key="${1:-}" val="${2:-}" p k kind found="" tmp
  if [ -z "$key" ] || [ "$#" -ne 2 ]; then
    echo "usage: auth.sh set KEY VALUE" >&2
    return 2
  fi
  while read -r k kind; do
    [ "$k" = "$key" ] && found="$kind"
  done < <(config_keys)
  for p in $(all_providers); do
    load_provider "$p" || continue
    while read -r k kind; do
      [ "$k" = "$key" ] && found="$kind"
    done < <("${p}_keys")
  done
  case "$found" in
    config) ;;
    secret)
      echo "auth: $key is a secret. Put it in $ENV_FILE yourself, in your own editor." >&2
      return 1
      ;;
    *)
      echo "auth: $key is not a key any adapter declares" >&2
      return 1
      ;;
  esac
  if [[ "$val" == *$'\n'* ]]; then
    echo "auth: value must be one line" >&2
    return 1
  fi
  tmp="$(mktemp "${ENV_FILE}.XXXXXX")"
  chmod 600 "$tmp"
  awk -v k="$key" -v v="$val" '
    BEGIN { done = 0 }
    $0 ~ "^[[:space:]]*(export[[:space:]]+)?" k "=" && !done { print k "=" v; done = 1; next }
    { print }
    END { if (!done) print k "=" v }
  ' "$ENV_FILE" >"$tmp" && mv "$tmp" "$ENV_FILE"
  echo "set $key in $ENV_FILE"
}

cmd_providers() {
  local p
  for p in $(all_providers); do
    load_provider "$p" || continue
    printf '%-12s methods: %s\n' "$p" "$("${p}_methods")"
  done
}

cmd_example_check() {
  local p key kind rc=0 example="$ROOT/.env.example"
  while read -r key kind; do
    if ! grep -qE "^[[:space:]]*#?[[:space:]]*${key}=" "$example"; then
      echo "missing from .env.example: $key (repos)"
      rc=1
    fi
  done < <(config_keys)
  for p in $(all_providers); do
    load_provider "$p" || { rc=1; continue; }
    while read -r key kind; do
      if ! grep -qE "^[[:space:]]*#?[[:space:]]*${key}=" "$example"; then
        echo "missing from .env.example: $key ($p)"
        rc=1
      fi
    done < <("${p}_keys")
  done
  [ "$rc" -eq 0 ] && echo ".env.example documents every adapter key"
  return "$rc"
}

main() {
  local cmd="${1:-check}"
  [ "$#" -gt 0 ] && shift
  case "$cmd" in
    providers) cmd_providers ;;
    example-check) cmd_example_check ;;
    check | login | status | set)
      load_env || exit 1
      "cmd_$cmd" "$@"
      ;;
    -h | --help | help) sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' ;;
    *)
      echo "auth: unknown command '$cmd' (check | login | status | set | providers | example-check)" >&2
      exit 2
      ;;
  esac
}

main "$@"
