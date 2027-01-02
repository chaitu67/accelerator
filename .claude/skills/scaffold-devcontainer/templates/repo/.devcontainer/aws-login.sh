#!/usr/bin/env bash
# AWS IAM Identity Center (SSO) login from inside the dev container, by device code: the CLI
# prints a URL and a code, you approve them in the browser on the host, and no port is needed.
# The profile and its token live in the dbx-dev-aws volume, so they survive rebuilds.
#
#   make login-aws AWS_PROFILE=<profile>
#
# The first time, `aws configure sso` asks for the start URL, SSO region, account and role (the
# AWS_SSO_* values in accelerator/.env). Later logins only refresh the token.
set -euo pipefail

profile="${1:-${AWS_PROFILE:-}}"
[ -n "$profile" ] || { echo "usage: make login-aws AWS_PROFILE=<profile>" >&2; exit 2; }

if [ -z "$(aws configure get sso_start_url --profile "$profile" 2>/dev/null)" ] &&
   [ -z "$(aws configure get sso_session --profile "$profile" 2>/dev/null)" ]; then
  echo "Profile $profile has no SSO settings yet: answer the prompts (start URL, region, account, role)."
  aws configure sso --use-device-code --profile "$profile"
else
  aws sso login --use-device-code --profile "$profile"
fi
aws sts get-caller-identity --profile "$profile" --query Arn --output text
