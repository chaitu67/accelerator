#!/usr/bin/env python3
"""Check that a rewritten SKILL.md kept every concrete detail of the original.

Collects from the OLD version: every inline `code` span and every non-blank line
inside fenced code blocks (commands, file paths, identifiers, config). Reports
each one that no longer appears in the NEW version.

Normalization applied to both sides before comparing, so legitimate refactor
changes are not reported:
  - whitespace collapsed
  - `.claude/skills/<any path>/<file>` and `${CLAUDE_SKILL_DIR}/<file>` -> `<file>`
  - old skill names -> new names, from docs/skill-rename-map.tsv

Usage:
  python3 scripts/check_preservation.py NEW_SKILL.md                    # old = git HEAD version of the same path
  python3 scripts/check_preservation.py NEW_SKILL.md --old REF:path     # old = a git object
  python3 scripts/check_preservation.py NEW_SKILL.md --old old/SKILL.md # old = a file
  python3 scripts/check_preservation.py NEW_SKILL.md --also extra.md    # count text in extra files (e.g. a shared
                                                                         # docs/known-issues/*.md the skill now links)

Exit 1 if anything is missing. Standard library only.
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
RENAME_MAP = REPO / "docs/skill-rename-map.tsv"


def load_renames():
    pairs = []
    if RENAME_MAP.exists():
        for line in RENAME_MAP.read_text().splitlines():
            if line.startswith("#") or not line.strip():
                continue
            old, new = line.split("\t")[:2]
            pairs.append((old, new))
    # Longest first so `3.2.1-authenticate-aws` is replaced before `3.2-...` could match a prefix.
    return sorted(pairs, key=lambda p: len(p[0]), reverse=True)


RENAMES = load_renames()

# Bare old skill numbers (`5.1`, `3.x`, `3.2.1`, `06`) and bare numbered group folders
# (`03-terraform-setup`), optionally with a trailing `/` or group-README path.
LEGACY_RE = re.compile(r"^(\d+(\.(\d+|x))*|\d\d-[a-z][a-z\-]*)(/|/README\.md)?$")


def normalize(text):
    text = re.sub(r"\$\{?CLAUDE_SKILL_DIR\}?/", "", text)
    text = re.sub(r"(?:\.\./)*\.?/?\.claude/skills/(?:[\w.\-]+/)*([\w.\-]+)", r"\1", text)
    # Numbered group-folder prefixes (`04-github-cicd/4.4-create-workflows`) -> the skill part.
    text = re.sub(r"(?<![\w.\-/])\d\d-[a-z][\w\-]*/((?:\d+\.)+\d+-[\w\-]+)", r"\1", text)
    for old, new in RENAMES:
        text = re.sub(r"(?<![\w.\-])" + re.escape(old) + r"(?![\w\-])", new, text)
    return re.sub(r"\s+", " ", text).strip()


def strip_frontmatter(text):
    lines = text.splitlines()
    if lines and lines[0].strip() == "---":
        for i in range(1, len(lines)):
            if lines[i].strip() == "---":
                return "\n".join(lines[i + 1:])
    return text


def tokens(text):
    out, fence = [], False
    for line in strip_frontmatter(text).splitlines():
        if line.lstrip().startswith(("```", "~~~")):
            fence = not fence
            continue
        if fence:
            if line.strip():
                out.append(line)
            continue
        out.extend(re.findall(r"`([^`\n]+)`", line))
    seen, uniq = set(), []
    for t in out:
        n = normalize(t)
        # Skip tokens that carry no information on their own.
        if len(n) < 3 or n in seen:
            continue
        seen.add(n)
        uniq.append((t.strip(), n))
    return uniq


def read_old(spec, new_path):
    if spec is None:
        rel = new_path.resolve().relative_to(REPO)
        spec = f"HEAD:{rel}"
    if ":" in spec and not Path(spec).exists():
        return subprocess.run(
            ["git", "-C", str(REPO), "show", spec], check=True, capture_output=True, text=True
        ).stdout
    return Path(spec).read_text(encoding="utf-8")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("new")
    ap.add_argument("--old")
    ap.add_argument("--also", action="append", default=[])
    a = ap.parse_args()
    new_path = Path(a.new)
    try:
        old_text = read_old(a.old, new_path)
    except subprocess.CalledProcessError as e:
        print(f"error: cannot read old version: {e.stderr.strip()}", file=sys.stderr)
        return 2
    haystack = normalize(new_path.read_text(encoding="utf-8"))
    for extra in a.also:
        haystack += " " + normalize(Path(extra).read_text(encoding="utf-8"))
    gone = [(raw, n) for raw, n in tokens(old_text) if n not in haystack]
    total = len(tokens(old_text))
    # Old numbering carries no content of its own; the rename retires it on purpose.
    legacy = [raw for raw, n in gone if LEGACY_RE.match(n)]
    missing = [raw for raw, n in gone if not LEGACY_RE.match(n)]
    if missing:
        print(f"MISSING {len(missing)}/{total}  {a.new}")
        for raw in missing:
            print(f"   - {raw}")
    else:
        print(f"KEPT {total - len(legacy)}/{total}  {a.new}")
    if legacy:
        print(f"   legacy numbering dropped (ok): {', '.join(legacy)}")
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
