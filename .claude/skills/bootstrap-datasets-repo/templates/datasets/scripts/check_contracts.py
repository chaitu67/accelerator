#!/usr/bin/env python3
"""Lint every contract against docs/dataset-standard.md. Runs in CI on every pull request.

    python3 scripts/check_contracts.py [contracts_dir]

Checks each contracts/<domain>/<name>.odcs.yaml: the published ODCS JSON schema (pinned
version, schema/), the standard's mandatory fields, that the folder is its domain and the file
name its name, and that no two contracts share an id or name.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

from standard_ingest.contract import ODCS_VERSION, load, schema_errors, validate  # noqa: E402


def main(argv: list[str]) -> int:
    root = Path(argv[0]) if argv else Path(__file__).resolve().parent.parent / "contracts"
    files = sorted(root.rglob("*.odcs.yaml"))
    if not files:
        print(f"no contracts under {root} -- nothing to check")
        return 0
    failures, ids, names = 0, {}, {}
    for path in files:
        rel = path.relative_to(root)
        try:
            doc = load(path)
            errs = schema_errors(doc) + validate(doc)
            if doc.get("apiVersion") != ODCS_VERSION:
                errs.append(f"apiVersion must be {ODCS_VERSION} (the pinned ODCS version)")
        except Exception as e:  # unreadable YAML
            errs, doc = [f"cannot read: {e}"], {}
        if len(rel.parts) != 2:
            errs.append("must sit at contracts/<domain>/<name>.odcs.yaml")
        else:
            if doc.get("domain") and rel.parts[0] != doc["domain"]:
                errs.append(f"folder {rel.parts[0]!r} is not the contract's domain {doc['domain']!r}")
            if doc.get("name") and rel.name != f"{doc['name']}.odcs.yaml":
                errs.append(f"file name must be {doc['name']}.odcs.yaml")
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
    print(f"\n{len(files) - failures}/{len(files)} contracts pass")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
