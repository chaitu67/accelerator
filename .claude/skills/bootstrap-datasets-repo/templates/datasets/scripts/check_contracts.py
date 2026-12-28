#!/usr/bin/env python3
"""Lint every dataset folder against docs/dataset-standard.md. Runs in CI on every pull request.

    python3 scripts/check_contracts.py [datasets_dir]

Checks each datasets/<domain>/<table>/contract.odcs.yaml: the published ODCS JSON schema
(pinned version, schema/), the standard's mandatory fields, that the folders are its domain and
its name (the table), and that no two contracts share an id or name. Also checks that nothing
else sits at the dataset level: every <domain>/<table>/ folder holds a contract, and pipeline.py
and job.yml come together (a dataset is drafted with its contract alone, then deployed with
both).
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

from standard_ingest.contract import (  # noqa: E402
    CONTRACT_FILE,
    JOB_FILE,
    ODCS_VERSION,
    PIPELINE_FILE,
    layout_errors,
    load,
    schema_errors,
    validate,
)


def main(argv: list[str]) -> int:
    root = Path(argv[0]) if argv else Path(__file__).resolve().parent.parent / "datasets"
    folders = sorted(p for p in root.glob("*/*") if p.is_dir()) if root.is_dir() else []
    if not folders:
        print(f"no dataset folders under {root} -- nothing to check")
        return 0
    stray = sorted(p for p in root.rglob("*.odcs.yaml") if p.parent not in folders or p.name != CONTRACT_FILE)
    failures, ids, names = 0, {}, {}
    for folder in folders:
        rel = folder.relative_to(root)
        path = folder / CONTRACT_FILE
        errs, doc = [], {}
        if not path.is_file():
            errs.append(f"no {CONTRACT_FILE} (every datasets/<domain>/<table>/ folder holds one)")
        else:
            try:
                doc = load(path)
                errs += schema_errors(doc) + validate(doc) + layout_errors(path, doc)
                if doc.get("apiVersion") != ODCS_VERSION:
                    errs.append(f"apiVersion must be {ODCS_VERSION} (the pinned ODCS version)")
            except Exception as e:  # unreadable YAML
                errs.append(f"cannot read: {e}")
        if (folder / PIPELINE_FILE).exists() != (folder / JOB_FILE).exists():
            errs.append(f"{PIPELINE_FILE} and {JOB_FILE} come together (deploy-data-contract writes both)")
        for key, seen in (("id", ids), ("name", names)):
            v = doc.get(key)
            if v in seen:
                errs.append(f"{key} {v!r} is also used by {seen[v]}")
            elif v:
                seen[v] = rel
        if errs:
            failures += 1
            print(f"FAIL  {rel}")
            for e in errs:
                print(f"        - {e}")
        else:
            print(f"PASS  {rel}")
    for p in stray:
        failures += 1
        print(f"FAIL  {p.relative_to(root)}\n        - contracts live only at <domain>/<table>/{CONTRACT_FILE}")
    print(f"\n{len(folders) + len(stray) - failures}/{len(folders) + len(stray)} datasets pass")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
