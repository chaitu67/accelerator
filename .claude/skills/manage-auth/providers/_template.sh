# shellcheck shell=bash
# Adapter template. Copy to providers/<name>.sh (lowercase, no leading underscore), replace
# "example" with <name> in every function, then add every key to .env.example and run
# `bash auth.sh example-check`. auth.sh skips files starting with "_", so this one is inert.
#
# Contract (docs/auth-standard.md). All functions are prefixed with the provider name.
#   <name>_methods            methods in preference order, space-separated; sso first if offered
#   <name>_keys               one ".env key + kind" per line; kind is config or secret
#   <name>_secrets_for M      the secret keys method M uses (others set alongside it are flagged)
#   <name>_check M            exit 0 if authenticated with method M; print the identity, no secret
#   <name>_login_<method>     one per method; sso opens a browser, key validates the .env keys
#
# Rules: read credentials only from the exported .env keys; never print a secret; never write a
# secret anywhere but where the tool itself keeps its browser-login token cache.

example_methods() { echo "key"; }

example_keys() {
  cat <<'EOF'
EXAMPLE_AUTH_METHOD config
EXAMPLE_BASE_URL config
EXAMPLE_API_TOKEN secret
EOF
}

example_secrets_for() {
  case "$1" in
    key) echo "EXAMPLE_API_TOKEN" ;;
  esac
}

example_check() {
  env_require EXAMPLE_BASE_URL EXAMPLE_API_TOKEN || return 1
  # Call a cheap "who am I" endpoint and print the identity, e.g.:
  # curl -fsS -H "Authorization: Bearer $EXAMPLE_API_TOKEN" "$EXAMPLE_BASE_URL/me" | ...
  return 1
}

example_login_key() {
  env_require EXAMPLE_BASE_URL EXAMPLE_API_TOKEN
}
