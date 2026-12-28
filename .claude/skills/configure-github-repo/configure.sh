#!/usr/bin/env bash
# Idempotent GitHub settings for the infra repo's Terraform pipeline:
#   - environment "production" (or the name given) with a required reviewer, deployable only
#     from protected branches: the approval gate in front of terraform-apply.yml
#   - branch protection on main: pull request with N approvals, no force pushes or deletions,
#     required status check "scan" when the security-scan workflow exists (the plan workflow is
#     path-filtered, so it cannot be a required check)
#   - delete head branches after merge
#
#   configure.sh [owner/repo] [--reviewer LOGIN] [--approvals N] [--environment NAME]
#                [--required-check NAME]... [--check]
#
# --required-check adds a status check main requires (repeatable), e.g. "validate" for the
# standard-datasets repo; "scan" is still added when the security-scan workflow exists.
#
# owner/repo defaults to the infra repo's origin. --check only reports the current settings.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACCELERATOR_ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
# Infra repo location: scripts/lib/infra.sh (INFRA_REPO_DIR / INFRA_REPO_URL in .env).
# shellcheck source=../../../scripts/lib/infra.sh
. "$ACCELERATOR_ROOT/scripts/lib/infra.sh"
# shellcheck source=../../../scripts/lib/auth.sh
. "$ACCELERATOR_ROOT/scripts/lib/auth.sh"
auth_init

SLUG="" REVIEWER="" APPROVALS=1 ENV_NAME=production CHECK_ONLY=0
EXTRA_CHECKS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --reviewer) REVIEWER="${2:?}"; shift 2 ;;
    --approvals) APPROVALS="${2:?}"; shift 2 ;;
    --environment) ENV_NAME="${2:?}"; shift 2 ;;
    --required-check) EXTRA_CHECKS+=("${2:?}"); shift 2 ;;
    --check) CHECK_ONLY=1; shift ;;
    -h | --help) sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) SLUG="$1"; shift ;;
  esac
done
[[ "$APPROVALS" =~ ^[0-6]$ ]] || { echo "Error: --approvals must be 0-6" >&2; exit 2; }

auth_ensure github

if [ -z "$SLUG" ]; then
  url="$(git -C "$INFRA_REPO" remote get-url origin 2>/dev/null || true)"
  SLUG="$(sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##' <<<"$url")"
fi
[[ "$SLUG" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || { echo "Error: could not resolve owner/repo (pass it)" >&2; exit 2; }
[ -n "$REVIEWER" ] || REVIEWER="$(gh api user --jq .login)"

echo "== $SLUG"
gh api "repos/$SLUG" --jq '"  visibility: \(.visibility), default branch: \(.default_branch), delete branch on merge: \(.delete_branch_on_merge)"'

# On a 404, gh api prints the error body to stdout, so judge by exit status, not output.
report() {
  local out
  echo "== current settings"
  if out="$(gh api "repos/$SLUG/environments/$ENV_NAME" \
    --jq '"  environment \(.name): reviewers=\([.protection_rules[]? | select(.type=="required_reviewers") | .reviewers[].reviewer.login] | join(",")), branch policy=\(.deployment_branch_policy // "any")"' \
    2>/dev/null)"; then echo "$out"; else echo "  environment $ENV_NAME: missing"; fi
  if out="$(gh api "repos/$SLUG/branches/main/protection" \
    --jq '"  main protection: approvals=\(.required_pull_request_reviews.required_approving_review_count // 0), checks=\(.required_status_checks.contexts // [] | join(",")), force pushes=\(.allow_force_pushes.enabled)"' \
    2>/dev/null)"; then echo "$out"; else echo "  main protection: missing"; fi
}

if [ "$CHECK_ONLY" -eq 1 ]; then
  report
  exit 0
fi

gh api "repos/$SLUG/branches/main" >/dev/null 2>&1 || {
  echo "Error: $SLUG has no main branch yet; publish the first commit (bootstrap-infra-repo) first." >&2
  exit 1
}

REVIEWER_ID="$(gh api "users/$REVIEWER" --jq .id)"
fail_hint() {
  echo "  GitHub refused this. On a private repo, environments with required reviewers and branch" >&2
  echo "  protection need a paid plan (GitHub Pro/Team); make the repo public or upgrade." >&2
}

echo "== environment $ENV_NAME (reviewer: $REVIEWER)"
gh api -X PUT "repos/$SLUG/environments/$ENV_NAME" --input - >/dev/null <<EOF || { fail_hint; exit 1; }
{
  "reviewers": [{"type": "User", "id": $REVIEWER_ID}],
  "deployment_branch_policy": {"protected_branches": true, "custom_branch_policies": false}
}
EOF
echo "  set."

CHECK_NAMES=("${EXTRA_CHECKS[@]+"${EXTRA_CHECKS[@]}"}")
if gh api "repos/$SLUG/contents/.github/workflows/security-scan.yml" >/dev/null 2>&1; then
  CHECK_NAMES+=("scan")
fi
CHECKS="$(python3 -c 'import json, sys; print(json.dumps(sys.argv[1:]))' "${CHECK_NAMES[@]+"${CHECK_NAMES[@]}"}")"
echo "== branch protection on main (approvals: $APPROVALS, required checks: $CHECKS)"
gh api -X PUT "repos/$SLUG/branches/main/protection" --input - >/dev/null <<EOF || { fail_hint; exit 1; }
{
  "required_status_checks": {"strict": false, "contexts": $CHECKS},
  "enforce_admins": false,
  "required_pull_request_reviews": {"required_approving_review_count": $APPROVALS},
  "restrictions": null,
  "allow_force_pushes": false,
  "allow_deletions": false
}
EOF
echo "  set."

echo "== delete head branches after merge"
gh api -X PATCH "repos/$SLUG" -F delete_branch_on_merge=true >/dev/null
echo "  set."

report
