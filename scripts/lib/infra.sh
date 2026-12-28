# shellcheck shell=bash
# Where the infrastructure ("infra") repo lives. Skill scripts source this instead of
# hardcoding a folder name:
#
#   . "$ACCELERATOR_ROOT/scripts/lib/infra.sh"
#   # now: INFRA_REPO = the infra repo checkout, INFRA_DIR = its Terraform root
#
# The resolution rules live in repos.sh, which also resolves the standard-datasets repo.

# shellcheck source=repos.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/repos.sh"

infra_resolve
