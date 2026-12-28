# shellcheck shell=bash
# AWS adapter. sso = IAM Identity Center: the profile's SSO settings are written into
# ~/.aws/config from .env, then `aws sso login` opens the browser. key = static access keys
# read straight from the exported .env keys (the CLI and the Terraform AWS provider both read
# AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY from the environment).

aws_methods() { echo "sso key"; }

aws_keys() {
  cat <<'EOF'
AWS_AUTH_METHOD config
AWS_PROFILE config
AWS_REGION config
AWS_SSO_START_URL config
AWS_SSO_REGION config
AWS_SSO_ACCOUNT_ID config
AWS_SSO_ROLE_NAME config
AWS_ACCESS_KEY_ID secret
AWS_SECRET_ACCESS_KEY secret
EOF
}

aws_secrets_for() {
  case "$1" in
    key) echo "AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY" ;;
  esac
}

aws_check() {
  local arn
  if [ "$1" = sso ]; then
    env_require AWS_PROFILE || return 1
    if [ -z "$(aws configure get sso_start_url --profile "$AWS_PROFILE" 2>/dev/null)" ]; then
      echo "  profile $AWS_PROFILE has no SSO settings; fill the AWS_SSO_* keys and run login" >&2
      return 1
    fi
    arn="$(env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN \
      aws sts get-caller-identity --profile "$AWS_PROFILE" --query Arn --output text 2>/dev/null)" || return 1
    echo "  $arn (profile $AWS_PROFILE)"
  else
    env_require AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY || return 1
    if [ -n "${AWS_PROFILE:-}" ]; then
      echo "  warn: AWS_PROFILE is set with AWS_AUTH_METHOD=key; the access keys win, leave AWS_PROFILE blank" >&2
    fi
    arn="$(env -u AWS_PROFILE aws sts get-caller-identity --query Arn --output text 2>/dev/null)" || return 1
    echo "  $arn (access keys from .env)"
  fi
}

aws_login_sso() {
  env_require AWS_PROFILE AWS_SSO_START_URL AWS_SSO_REGION AWS_SSO_ACCOUNT_ID AWS_SSO_ROLE_NAME || return 1
  local p="$AWS_PROFILE"
  echo "  writing SSO settings for profile '$p' into ~/.aws/config (from .env)"
  aws configure set sso_start_url "$AWS_SSO_START_URL" --profile "$p" &&
    aws configure set sso_region "$AWS_SSO_REGION" --profile "$p" &&
    aws configure set sso_account_id "$AWS_SSO_ACCOUNT_ID" --profile "$p" &&
    aws configure set sso_role_name "$AWS_SSO_ROLE_NAME" --profile "$p" &&
    aws configure set region "${AWS_REGION:-$AWS_SSO_REGION}" --profile "$p" || return 1
  echo "  opening the browser: aws sso login --profile $p"
  env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY aws sso login --profile "$p"
}

aws_login_key() {
  # Nothing to log in to: the keys in .env are the credentials. Validate they are present.
  env_require AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
}
