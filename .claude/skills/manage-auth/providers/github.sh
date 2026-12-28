# shellcheck shell=bash
# GitHub adapter. sso = `gh auth login --web` (browser device flow; the token lives in the OS
# keychain, owned by gh). key = GH_TOKEN from .env, which gh reads from the environment and
# prefers over its keychain login.

github_methods() { echo "sso key"; }

github_keys() {
  cat <<'EOF'
GITHUB_AUTH_METHOD config
GH_HOST config
GH_TOKEN secret
EOF
}

github_secrets_for() {
  case "$1" in
    key) echo "GH_TOKEN" ;;
  esac
}

github_check() {
  local login host="${GH_HOST:-github.com}"
  if [ "$1" = sso ]; then
    login="$(env -u GH_TOKEN -u GITHUB_TOKEN gh api --hostname "$host" user -q .login 2>/dev/null)" || return 1
    echo "  $login @ $host (gh browser login)"
  else
    env_require GH_TOKEN || return 1
    login="$(env -u GITHUB_TOKEN gh api --hostname "$host" user -q .login 2>/dev/null)" || return 1
    echo "  $login @ $host (GH_TOKEN from .env)"
  fi
}

github_login_sso() {
  local host="${GH_HOST:-github.com}"
  echo "  opening the browser: gh auth login --web --hostname $host"
  env -u GH_TOKEN -u GITHUB_TOKEN gh auth login --web --hostname "$host" --git-protocol https
}

github_login_key() {
  env_require GH_TOKEN
}
