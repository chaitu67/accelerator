#!/usr/bin/env python3
"""Fail when a skill's Terraform templates drift from a live infrastructure repo.

Skills scaffold Terraform from `.claude/skills/<skill>/templates/`:
  templates/infrastructure/<path>       a whole file, written to <repo>/infrastructure/<path>
  templates/append/<file>.<name>.tf     `variable`/`output` blocks appended to
                                        <repo>/infrastructure/<file>.tf; each block is
                                        compared with the live block of the same name
  templates/repo/<path>                 a whole file outside infrastructure/, written to
                                        <repo>/<path> (docs the infra repo keeps in sync)
  templates/seed/<path>                 written once when the infra repo is bootstrapped, then
                                        owned by that repo (e.g. a registry it extends): never
                                        checked here
  templates/datasets/<path>             a whole file of the standard-datasets repo, written to
                                        <datasets repo>/<path>
Shared standards kept in this repo and copied verbatim into the infra repo (SHARED below), or
into the standard-datasets repo (DATASETS_SHARED), are checked too. The datasets repo is checked
only when a checkout of it is found (--datasets-live, else DATASETS_REPO_DIR, else
<infra repo name>-standard-datasets next to the accelerator).

In Terraform and shell files, comments and `description` strings are ignored: an instance repo
may word them for its own account. Other files (Markdown, YAML) are compared line by line,
ignoring only blank lines and trailing spaces. Any other difference is drift. A template whose target does not exist in the live repo
is reported as SKIP (that skill has not been used there), not drift.

  python3 scripts/check_template_drift.py                              # default: the infra repo
  python3 scripts/check_template_drift.py --live ../databricks --diff   # show normalized diffs
"""
import argparse
import difflib
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SKILLS = REPO / ".claude/skills"
# (accelerator path, infra repo path): standards that live here and are copied into the infra repo.
SHARED = [
    ("docs/naming-conventions.md", "docs/naming-conventions.md"),
    ("tool-versions", "tool-versions"),
]
DATASETS_SHARED = [
    ("docs/dataset-standard.md", "docs/dataset-standard.md"),
    ("docs/naming-conventions.md", "docs/naming-conventions.md"),
    ("tool-versions", "tool-versions"),
]
CODE_SUFFIXES = (".tf", ".sh", ".tfvars", ".hcl")
DESC_RE = re.compile(r'^(\s*description\s*=\s*)"(?:[^"\\]|\\.)*"\s*$')


def normalize(text, code=True):
    """Code: drop comments, blank lines and description values; collapse runs of whitespace.
    Other text: drop blank lines and trailing spaces only."""
    if not code:
        return [l.rstrip() for l in text.splitlines() if l.strip()]
    out = []
    for line in text.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith(("#", "//")):
            continue
        line = DESC_RE.sub(r'\1"_"', line)
        out.append(" ".join(line.split()))
    return out


def block(text, name):
    """Return the top-level `variable "<name>"` or `output "<name>"` block from a .tf file."""
    m = re.search(r'^(variable|output) "%s" \{.*?^\}' % re.escape(name), text, re.S | re.M)
    return m.group(0) if m else None


def targets(skill_dir, live):
    tpl = skill_dir / "templates"
    for f in sorted((tpl / "infrastructure").rglob("*")) if (tpl / "infrastructure").is_dir() else []:
        if f.is_file():
            rel = f.relative_to(tpl / "infrastructure")
            t = live / "infrastructure" / rel
            yield f, f"infrastructure/{rel.as_posix()}", (t.read_text(encoding="utf-8") if t.is_file() else None)
    for f in sorted((tpl / "repo").rglob("*")) if (tpl / "repo").is_dir() else []:
        if f.is_file():
            rel = f.relative_to(tpl / "repo").as_posix()
            t = live / rel
            yield f, rel, (t.read_text(encoding="utf-8") if t.is_file() else None)
    for f in sorted((tpl / "append").glob("*.tf")) if (tpl / "append").is_dir() else []:
        file_stem = f.stem.split(".", 1)[0]
        t = live / "infrastructure" / f"{file_stem}.tf"
        text = t.read_text(encoding="utf-8") if t.is_file() else ""
        # An append template may hold several blocks; compare each with its live namesake.
        for kind, name in re.findall(r'^(variable|output) "(\w+)"', f.read_text(encoding="utf-8"), re.M):
            yield (f, name), f"infrastructure/{file_stem}.tf :: {kind} {name}", block(text, name)


def datasets_targets(skill_dir, live):
    tpl = skill_dir / "templates" / "datasets"
    for f in sorted(tpl.rglob("*")) if tpl.is_dir() else []:
        if f.is_file() and "__pycache__" not in f.parts:
            rel = f.relative_to(tpl).as_posix()
            t = live / rel
            yield f, rel, (t.read_text(encoding="utf-8") if t.is_file() else None)


def default_datasets_live(infra_live):
    """Same order as scripts/lib/repos.sh datasets_resolve, minus .env."""
    import os
    d = os.environ.get("DATASETS_REPO_DIR")
    if d:
        return Path(d) if os.path.isabs(d) else REPO.parent / d
    url = os.environ.get("DATASETS_REPO_URL")
    if url:
        return REPO.parent / url.rstrip("/").split("/")[-1].split(":")[-1].removesuffix(".git")
    return REPO.parent / f"{Path(infra_live).resolve().name}-standard-datasets"


def default_live():
    """Same order as scripts/lib/infra.sh, minus .env (pass --live or export INFRA_REPO_DIR)."""
    import os
    d = os.environ.get("INFRA_REPO_DIR")
    if d:
        return Path(d) if os.path.isabs(d) else REPO.parent / d
    name = None
    url = os.environ.get("INFRA_REPO_URL")
    if not url:
        lst = REPO / ".claude/skills/clone-sibling-repos/repos.txt"
        if lst.exists():
            url = next((l.strip() for l in lst.read_text().splitlines() if l.strip() and not l.strip().startswith("#")), None)
    if url:
        name = url.rstrip("/").split("/")[-1].split(":")[-1].removesuffix(".git")
    return REPO.parent / (name or "databricks")


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--live", default=str(default_live()), help="path to the live infrastructure repo (default: INFRA_REPO_DIR, else repos.txt, else ../databricks)")
    ap.add_argument("--datasets-live", help="path to the standard-datasets repo (default: DATASETS_REPO_DIR, else <infra name>-standard-datasets); 'none' skips it")
    ap.add_argument("--diff", action="store_true", help="print normalized diffs for drifted files")
    args = ap.parse_args(argv)
    live = Path(args.live).resolve()
    if not (live / "infrastructure").is_dir():
        print(f"error: {live}/infrastructure not found", file=sys.stderr)
        return 2
    drift = same = skip = 0
    groups = [(d.name, targets(d, live)) for d in sorted(SKILLS.iterdir()) if (d / "templates").is_dir()]
    groups.append(("(shared)", (
        (REPO / src, dst, (live / dst).read_text(encoding="utf-8") if (live / dst).is_file() else None)
        for src, dst in SHARED)))
    ds = None if args.datasets_live == "none" else Path(args.datasets_live or default_datasets_live(live)).resolve()
    if ds and (ds / "databricks.yml").is_file():
        print(f"(datasets repo: {ds})")
        groups += [(f"{d.name}", datasets_targets(d, ds)) for d in sorted(SKILLS.iterdir()) if (d / "templates" / "datasets").is_dir()]
        groups.append(("(shared, datasets)", (
            (REPO / src, dst, (ds / dst).read_text(encoding="utf-8") if (ds / dst).is_file() else None)
            for src, dst in DATASETS_SHARED)))
    elif args.datasets_live not in (None, "none"):
        print(f"error: {ds}/databricks.yml not found", file=sys.stderr)
        return 2
    for owner, items in groups:
        for tpl, where, live_text in items:
            label = f"{owner:24} {where}"
            if live_text is None:
                skip += 1
                print(f"SKIP   {label}  (not in live repo)")
                continue
            if isinstance(tpl, tuple):
                tpl_text = block(tpl[0].read_text(encoding="utf-8"), tpl[1])
            else:
                tpl_text = tpl.read_text(encoding="utf-8")
            code = isinstance(tpl, tuple) or tpl.suffix in CODE_SUFFIXES
            a, b = normalize(tpl_text, code), normalize(live_text, code)
            if a == b:
                same += 1
                continue
            drift += 1
            print(f"DRIFT  {label}")
            if args.diff:
                for d in difflib.unified_diff(a, b, "template", "live", lineterm="", n=1):
                    print(f"         {d}")
    print(f"\n{same} same, {drift} drift, {skip} skipped (live: {live})")
    if drift:
        print("Sync the template from the live repo (or fix the live repo), then re-run.")
    return 1 if drift else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
