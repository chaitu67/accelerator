# shellcheck shell=bash
# The only loader for local auth settings and credentials: accelerator/.env.
#
# Source it, then call load_env:
#
#   . "$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)/scripts/lib/env.sh"
#   load_env || exit 1
#
# Contract (docs/auth-standard.md):
# - .env is KEY=VALUE lines. Blank lines and # comments are ignored. An optional leading
#   `export ` is allowed. Values may be wrapped in single or double quotes. An unquoted value
#   ends at ` #` (inline comment).
# - The file is parsed, never executed: no eval, no command substitution, no expansion.
# - An empty value means "not set": it is skipped, so the blanks in .env.example never clear
#   anything.
# - Locally, .env wins over the shell. When it overrides a different shell value it says so
#   on stderr (the key name only, never a value).
# - It refuses to load a .env that git tracks or that other users can read.
# - Values are never printed.
#
# Under CI (CI=true) with no .env present, load_env is a no-op: CI authenticates with OIDC.

_env_root() {
  git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel
}

_env_perms() {
  stat -f %Lp "$1" 2>/dev/null || stat -c %a "$1" 2>/dev/null
}

load_env() {
  local root file perms line key val n=0
  root="$(_env_root)" || return 1
  file="${ACCELERATOR_ENV_FILE:-$root/.env}"

  if [ ! -f "$file" ]; then
    if [ "${CI:-}" = "true" ]; then
      return 0
    fi
    echo "env.sh: $file not found. Create it: cp $root/.env.example $file && chmod 600 $file" >&2
    echo "        then fill it in (see the manage-auth skill)." >&2
    return 1
  fi

  if git -C "$root" ls-files --error-unmatch "$file" >/dev/null 2>&1; then
    echo "env.sh: refusing to load $file: it is tracked by git. Run: git rm --cached $file" >&2
    return 1
  fi

  perms="$(_env_perms "$file")"
  case "$perms" in
    600 | 400) ;;
    *)
      echo "env.sh: refusing to load $file: permissions are $perms. Run: chmod 600 $file" >&2
      return 1
      ;;
  esac

  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line="${line%$'\r'}"
    if [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]]; then
      continue
    fi
    if [[ ! "$line" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      echo "env.sh: $file line $n is not KEY=VALUE; skipped" >&2
      continue
    fi
    key="${BASH_REMATCH[2]}"
    val="${BASH_REMATCH[3]}"

    if [[ "$val" =~ ^\"(.*)\"[[:space:]]*(#.*)?$ ]] || [[ "$val" =~ ^\'(.*)\'[[:space:]]*(#.*)?$ ]]; then
      val="${BASH_REMATCH[1]}"
    else
      val="${val%%[[:space:]]#*}"
      val="${val%"${val##*[![:space:]]}"}"
    fi

    [ -z "$val" ] && continue

    if [ -n "${!key+x}" ] && [ "${!key}" != "$val" ]; then
      echo "env.sh: $key from .env overrides a different value in your shell" >&2
    fi
    export "$key=$val"
  done <"$file"
}

# env_require KEY... : fails, naming every missing key (never a value), if any is unset or empty.
env_require() {
  local key missing=""
  for key in "$@"; do
    [ -n "${!key:-}" ] || missing="$missing $key"
  done
  if [ -n "$missing" ]; then
    echo "env.sh: missing in .env:$missing" >&2
    return 1
  fi
}
