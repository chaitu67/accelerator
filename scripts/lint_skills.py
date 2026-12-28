#!/usr/bin/env python3
"""Lint SKILL.md files against docs/skill-standard.md.

Usage:
  python3 scripts/lint_skills.py                 # every SKILL.md under .claude/skills and templates/skill
  python3 scripts/lint_skills.py path/SKILL.md   # specific files
  python3 scripts/lint_skills.py --summary       # one line per file

Exit code 1 if any file has errors. Standard library only.
"""
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent

NAME_RE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
NAME_MAX = 64            # Anthropic spec
DESC_MAX = 1024          # Anthropic spec
DESC_TARGET = 400        # ours: descriptions load every session
BODY_MAX_LINES = 500     # Anthropic: keep SKILL.md body under 500 lines
RESERVED = ("anthropic", "claude")

METADATA_ENUMS = {
    "layer": {"foundation", "platform", "organization", "data", "governance"},
    "kind": {"bootstrap", "capability", "workflow", "router", "cross-cutting"},
    "risk": {"read-only", "writes-docs", "writes-code", "writes-infra", "destructive"},
}

# (H2 title, fixed H3 titles or None for "no H3 allowed"; "STEPS" = Step N pattern)
SKELETON = [
    ("Goal", []),
    ("When to use", ["Use when", "Do not use when"]),
    ("Inputs", ["From the user", "From the repo", "From upstream skills"]),
    ("Prerequisites", []),
    ("Workflow", "STEPS"),
    ("Outputs", ["Files changed", "Report to the user"]),
    ("Verification", []),
    ("Rules", ["Always", "Never"]),
    ("Known issues", []),
    ("References", []),
]
STEP_RE = re.compile(r"^Step (\d+): \S.*$")


def parse_frontmatter(lines):
    """Return (fields, metadata, body_start_index, errors). Minimal YAML subset."""
    errors = []
    if not lines or lines[0].strip() != "---":
        return {}, {}, 0, ["frontmatter: '---' must be line 1"]
    try:
        end = next(i for i in range(1, len(lines)) if lines[i].strip() == "---")
    except StopIteration:
        return {}, {}, 0, ["frontmatter: no closing '---'"]
    fields, metadata, in_meta = {}, {}, False
    for raw in lines[1:end]:
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        if raw.startswith((" ", "\t")):
            if in_meta:
                k, _, v = raw.strip().partition(":")
                metadata[k.strip()] = v.strip()
            continue
        in_meta = False
        k, _, v = raw.partition(":")
        k, v = k.strip(), v.strip()
        if k == "metadata":
            in_meta = True
            continue
        fields[k] = v.strip("'\"")
    return fields, metadata, end + 1, errors


def check_frontmatter(fields, metadata):
    errs, warns = [], []
    name = fields.get("name", "")
    if not name:
        errs.append("name: missing")
    else:
        if not NAME_RE.match(name):
            errs.append(f"name '{name}': only lowercase letters, numbers, hyphens allowed")
        if len(name) > NAME_MAX:
            errs.append(f"name: {len(name)} chars > {NAME_MAX}")
        if any(r in name for r in RESERVED):
            errs.append("name: contains reserved word anthropic/claude")
        if re.match(r"^\d", name):
            errs.append("name: starts with a number; ordering belongs in metadata, not the name")
    desc = fields.get("description", "")
    if not desc:
        errs.append("description: missing")
    else:
        if len(desc) > DESC_MAX:
            errs.append(f"description: {len(desc)} chars > {DESC_MAX}")
        elif len(desc) > DESC_TARGET:
            warns.append(f"description: {len(desc)} chars, target is under {DESC_TARGET}")
        if "Use when" not in desc:
            errs.append("description: must contain 'Use when'")
        if re.match(r"^(I|You|We)\b", desc):
            errs.append("description: write in third person")
    for key, allowed in METADATA_ENUMS.items():
        val = metadata.get(key)
        if not val:
            errs.append(f"metadata.{key}: missing")
        elif val not in allowed:
            errs.append(f"metadata.{key} '{val}': must be one of {sorted(allowed)}")
    req = metadata.get("requires")
    if req is None:
        errs.append("metadata.requires: missing (use [] if none)")
    elif not (req.startswith("[") and req.endswith("]")):
        errs.append("metadata.requires: must be an inline list, e.g. [a, b] or []")
    return errs, warns


def headings(body_lines):
    """Yield (level, title, line_no) outside fenced code blocks."""
    fence = False
    for i, line in enumerate(body_lines):
        if line.lstrip().startswith(("```", "~~~")):
            fence = not fence
            continue
        if fence:
            continue
        m = re.match(r"^(#{1,6}) (.+?)\s*$", line)
        if m:
            yield len(m.group(1)), m.group(2), i


def check_structure(body_lines):
    errs = []
    hs = list(headings(body_lines))
    h1 = [h for h in hs if h[0] == 1]
    if len(h1) != 1:
        errs.append(f"structure: expected exactly one H1, found {len(h1)}")
    h2s = [h[1] for h in hs if h[0] == 2]
    expected = [s[0] for s in SKELETON]
    if h2s != expected:
        missing = [s for s in expected if s not in h2s]
        extra = [s for s in h2s if s not in expected]
        if missing:
            errs.append(f"structure: missing H2 {missing}")
        if extra:
            errs.append(f"structure: non-standard H2 {extra}")
        if not missing and not extra:
            errs.append(f"structure: H2 order must be {expected}")
        return errs  # H3 checks are noise until H2s are right

    # Group H3/H4 under their H2.
    current, children = None, {s: [] for s in expected}
    for level, title, _ in hs:
        if level == 2:
            current = title
        elif level >= 3 and current:
            children[current].append((level, title))
    for title, rule in SKELETON:
        kids = children[title]
        if rule == "STEPS":
            h3 = [t for lv, t in kids if lv == 3]
            if not h3:
                errs.append("Workflow: needs at least one '### Step 1: <verb phrase>'")
            for n, t in enumerate(h3, 1):
                m = STEP_RE.match(t)
                if not m:
                    errs.append(f"Workflow: H3 '{t}' must be 'Step N: <verb phrase>'")
                elif int(m.group(1)) != n:
                    errs.append(f"Workflow: '{t}' out of sequence, expected Step {n}")
            continue
        deeper = [t for lv, t in kids if lv >= 4]
        if deeper:
            errs.append(f"{title}: H4+ only allowed inside Workflow, found {deeper}")
        h3 = [t for lv, t in kids if lv == 3]
        if h3 != rule:
            errs.append(f"{title}: H3s must be exactly {rule or 'none'}, found {h3 or 'none'}")
    return errs


def check_links(path, body_lines):
    errs = []
    text = "\n".join(body_lines)
    for target in re.findall(r"\]\(([^)#\s]+)(?:#[^)]*)?\)", text):
        if re.match(r"^[a-z]+://", target) or target.startswith("mailto:"):
            continue
        if not (path.parent / target).exists():
            errs.append(f"link: '{target}' does not resolve")
    return errs


SKILLS_DIR = REPO / ".claude/skills"


def known_skills():
    return {d.name for d in SKILLS_DIR.iterdir() if (d / "SKILL.md").is_file()} if SKILLS_DIR.is_dir() else set()


def check_location(path, fields, metadata):
    """Skills live flat at .claude/skills/<name>/SKILL.md: Claude Code only discovers that depth."""
    errs = []
    try:
        rel = path.relative_to(SKILLS_DIR)
    except ValueError:
        return errs  # template or a skill outside this repo's skills folder
    if len(rel.parts) != 2:
        errs.append(f"location: must be .claude/skills/<name>/SKILL.md (one level deep), found {rel}")
    elif rel.parts[0] != fields.get("name"):
        errs.append(f"location: folder '{rel.parts[0]}' must equal name '{fields.get('name')}'")
    known = known_skills()
    req = metadata.get("requires", "[]").strip("[]")
    for r in [x.strip() for x in req.split(",") if x.strip()]:
        if r not in known:
            errs.append(f"metadata.requires: '{r}' is not a skill in .claude/skills/")
    return errs


# ---------------------------------------------------------------- auth rules (docs/auth-standard.md)
# Skills whose scripts own a tool's config or only install tools; every other skill script
# authenticates through scripts/lib/auth.sh (which loads accelerator/.env).
AUTH_EXEMPT = {"manage-auth", "setup-local-env"}
AUTH_LIB_RE = re.compile(r"scripts/lib/(auth|env)\.sh")
# A CLI in command position: line start, after ; && || | ( $( or a shell keyword.
CLI_CMD_RE = re.compile(r"(?:^|[;&|(]|\$\(|\b(?:if|then|else|do|!|while|until|time|exec)\s)\s*(aws|databricks|gh)\s+[a-z]")
AUTH_RULES = [
    (re.compile(r"(?:\$HOME|\$\{HOME\}|~)/\.(?:databrickscfg|aws/(?:credentials|config))"),
     "reads a credential file directly; use scripts/lib/auth.sh"),
    (re.compile(r"(?:--profile|\s-p)\s+[\"']?(?:[A-Z][A-Z0-9_-]*|default)(?:[\"'\s;)]|$)"),
     "hardcodes a profile name; use the .env profile (e.g. \"$DATABRICKS_WORKSPACE_PROFILE\")"),
    (re.compile(r"\bAWS_PROFILE=[\"']?[A-Za-z]"),
     "hardcodes AWS_PROFILE; it comes from .env"),
    (re.compile(r"\b(?:grep|sed|awk)\b[^|]*\b(?:aws_profile|databricks_profile|databricks_account_profile)\b"),
     "reads an auth profile from tfvars; profiles come from .env"),
    (re.compile(r"\b(?:gh auth (?:login|status)|databricks auth login|aws sso login|aws configure)\b"),
     "runs a login/auth command itself; use auth_ensure (scripts/lib/auth.sh)"),
]


HEREDOC_RE = re.compile(r"<<-?\s*['\"]?([A-Za-z_][A-Za-z0-9_]*)['\"]?")


def _code_lines(text):
    """Script lines that run: not comments, not echo/printf text, not heredoc bodies (generated
    files or printed help)."""
    terminator = None
    for n, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if terminator:
            if stripped == terminator:
                terminator = None
            continue
        m = HEREDOC_RE.search(line)
        if m and not stripped.startswith("#"):
            terminator = m.group(1)
        if not stripped or stripped.startswith("#"):
            continue
        if re.match(r"^(?:echo|printf)\b", stripped):
            continue
        yield n, line


# Infra repo location (scripts/lib/infra.sh): never a hardcoded folder name.
INFRA_LOCATION_RE = re.compile(
    r"\$\{?WORKSPACE_ROOT\}?/databricks\b|[\"'/]databricks/infrastructure\b|[\"'/]databricks-standard-datasets\b"
)


def check_infra_location(path):
    """Skill scripts resolve the infra and datasets repos through scripts/lib/repos.sh (or infra.sh)."""
    try:
        rel = path.relative_to(SKILLS_DIR)
    except ValueError:
        return []
    if len(rel.parts) != 2:
        return []
    errs = []
    for script in sorted(list(path.parent.glob("*.sh")) + list(path.parent.glob("providers/*.sh"))):
        for n, line in _code_lines(script.read_text(encoding="utf-8")):
            if INFRA_LOCATION_RE.search(line):
                errs.append(f"infra: {script.relative_to(path.parent)}:{n} hardcodes a repo location; source scripts/lib/repos.sh (or infra.sh)")
    return errs


def check_auth_scripts(path):
    """Every shell script of the skill (top level and providers/) follows the auth standard."""
    try:
        rel = path.relative_to(SKILLS_DIR)
    except ValueError:
        return []
    if len(rel.parts) != 2 or rel.parts[0] in AUTH_EXEMPT:
        return []
    errs = []
    for script in sorted(list(path.parent.glob("*.sh")) + list(path.parent.glob("providers/*.sh"))):
        text = script.read_text(encoding="utf-8")
        name = script.relative_to(path.parent)
        uses_cli = False
        for n, line in _code_lines(text):
            for rule, msg in AUTH_RULES:
                if rule.search(line):
                    errs.append(f"auth: {name}:{n} {msg}")
            if CLI_CMD_RE.search(line):
                uses_cli = True
        if uses_cli and not AUTH_LIB_RE.search(text):
            errs.append(f"auth: {name} calls aws/databricks/gh but never sources scripts/lib/auth.sh")
    return errs


def lint(path):
    lines = path.read_text(encoding="utf-8").splitlines()
    fields, metadata, start, errs = parse_frontmatter(lines)
    warns = []
    if not errs:
        e, w = check_frontmatter(fields, metadata)
        errs += e
        warns += w
        errs += check_location(path, fields, metadata)
    body = lines[start:]
    if len(body) > BODY_MAX_LINES:
        errs.append(f"body: {len(body)} lines > {BODY_MAX_LINES}")
    errs += check_structure(body)
    errs += check_links(path, body)
    errs += check_auth_scripts(path)
    errs += check_infra_location(path)
    return errs, warns


def main(argv):
    summary = "--summary" in argv
    args = [a for a in argv if not a.startswith("--")]
    if args:
        files = [Path(a).resolve() for a in args]
    else:
        files = sorted((REPO / ".claude/skills").rglob("SKILL.md")) + [REPO / "templates/skill/SKILL.md"]
    failed = 0
    for f in files:
        errs, warns = lint(f)
        try:
            rel = f.relative_to(REPO)
        except ValueError:
            rel = f
        status = "FAIL" if errs else "PASS"
        failed += bool(errs)
        if summary:
            print(f"{status}  {len(errs):>2} errors  {rel}")
            continue
        print(f"{status}  {rel}")
        for e in errs:
            print(f"   error: {e}")
        for w in warns:
            print(f"   warn:  {w}")
    print(f"\n{len(files) - failed}/{len(files)} pass")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
