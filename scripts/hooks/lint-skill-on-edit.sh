#!/usr/bin/env bash
# PostToolUse hook (Write|Edit): lint any SKILL.md in a repo that has scripts/lint_skills.py.
# Exit 2 feeds the linter output back to Claude so it fixes the skill; anything else is silent.
set -uo pipefail
f="$(jq -r '.tool_input.file_path // .tool_response.filePath // empty')"
case "$f" in */SKILL.md) ;; *) exit 0 ;; esac
root="$(git -C "$(dirname "$f")" rev-parse --show-toplevel 2>/dev/null)" || exit 0
[ -f "$root/scripts/lint_skills.py" ] || exit 0
if out="$(python3 "$root/scripts/lint_skills.py" "$f" 2>&1)"; then
  exit 0
fi
{
  echo "$out"
  echo "This SKILL.md does not meet the accelerator skill standard (docs/skill-standard.md). Fix it and re-run the linter."
} >&2
exit 2
