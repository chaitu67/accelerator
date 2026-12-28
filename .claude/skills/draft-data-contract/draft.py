#!/usr/bin/env python3
"""Profile a landed file and write its ODCS contract (docs/dataset-standard.md).

    draft.py profile FILE --format csv|json|parquet [--option key=value ...] > profile.json
    draft.py write --profile profile.json --answers answers.json --out CONTRACT.odcs.yaml
                   --rules <datasets repo>/src [--force]

profile: DuckDB reads the file and reports per column its suggested table name (snake case),
type (Spark physicalType + ODCS logicalType), nulls, distinct values, examples, a PII hint and a
suggested classification, plus row count and candidate primary keys. Offline.

write: merges the profile with the answers the user gave (answers.example.json shows the
shape), builds an ODCS v3.2.0 contract, checks it with the datasets repo's own rules
(src/standard_ingest/contract.py: the standard, plus the published ODCS schema when jsonschema is
installed) and writes it only if it passes. Examples of confidential or restricted columns are
never copied from the file.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import uuid
from pathlib import Path

ISO_DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
ISO_TS = re.compile(r"^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?$")
PII_NAMES = re.compile(
    r"(^|_)(e_?mail|phone|mobile|ssn|social_security|passport|tax_id|national_id|dob|birth|"
    r"first_name|last_name|full_name|surname|address|street|postcode|zip|ip_address|iban|card)(_|$)"
)
EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
PHONE = re.compile(r"^\+?[\d\s().-]{7,}$")
REDACTED = "<redacted>"


def snake(name: str) -> str:
    s = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", name.strip())
    s = re.sub(r"[^0-9A-Za-z]+", "_", s).strip("_").lower()
    s = re.sub(r"_+", "_", s)
    return s if re.match(r"^[a-z]", s or "") else f"col_{s}" if s else "col"


def spark_type(duck: str) -> tuple[str, str]:
    """DuckDB type -> (Spark physicalType, ODCS logicalType)."""
    t = duck.upper()
    if t in ("TINYINT", "SMALLINT", "INTEGER", "UTINYINT", "USMALLINT"):
        return "int", "integer"
    if t in ("BIGINT", "UINTEGER", "HUGEINT", "UBIGINT"):
        return "bigint", "integer"
    if t in ("DOUBLE", "FLOAT", "REAL"):
        return "double", "number"
    m = re.match(r"DECIMAL\((\d+),\s*(\d+)\)", t)
    if m:
        return f"decimal({m.group(1)},{m.group(2)})", "number"
    if t == "DATE":
        return "date", "date"
    if t.startswith("TIMESTAMP"):
        return "timestamp", "timestamp"
    if t == "BOOLEAN":
        return "boolean", "boolean"
    return "string", "string"


def reader_sql(fmt: str, options: dict, file: str) -> str:
    path = sql_literal(file)
    if fmt == "csv":
        opts = {"header": options.get("header", "true"), "auto_detect": "true"}
        if "delimiter" in options:
            opts["delim"] = options["delimiter"]
        if "encoding" in options:
            opts["encoding"] = options["encoding"]
        args = ", ".join(f"{k}={sql_literal(v)}" for k, v in opts.items())
        return f"read_csv({path}, {args})"
    if fmt == "json":
        return f"read_json_auto({path})"
    if fmt == "parquet":
        return f"read_parquet({path})"
    raise SystemExit(f"unsupported format {fmt!r} (csv, json, parquet)")


def sql_literal(v) -> str:
    if isinstance(v, bool) or (isinstance(v, str) and v.lower() in ("true", "false")):
        return str(v).lower()
    return "'" + str(v).replace("'", "''") + "'"


def profile(path: str, fmt: str, options: dict) -> dict:
    import duckdb

    con = duckdb.connect()
    rel_sql = reader_sql(fmt, options, path)
    con.execute(f"CREATE VIEW f AS SELECT * FROM {rel_sql}")
    cols = con.execute("DESCRIBE f").fetchall()
    rows = con.execute("SELECT count(*) FROM f").fetchone()[0]
    raw = None
    if fmt == "csv":  # untyped copy, to check that inferred dates/timestamps are ISO (Spark casts)
        con.execute(f"CREATE VIEW r AS SELECT * FROM {rel_sql.replace('auto_detect=true', 'all_varchar=true')}")
        raw = "r"
    out_cols, used = [], set()
    for name, duck_type, *_ in cols:
        q = '"' + name.replace('"', '""') + '"'
        nulls, distinct = con.execute(f"SELECT count(*) - count({q}), count(DISTINCT {q}) FROM f").fetchone()
        examples = [str(r[0]) for r in con.execute(f"SELECT DISTINCT {q} FROM f WHERE {q} IS NOT NULL ORDER BY 1 LIMIT 3").fetchall()]
        physical, logical = spark_type(duck_type)
        warnings = []
        if raw and physical in ("date", "timestamp"):
            pattern = ISO_DATE if physical == "date" else ISO_TS
            vals = [r[0] for r in con.execute(f"SELECT DISTINCT {q} FROM {raw} WHERE {q} IS NOT NULL ORDER BY 1 LIMIT 200").fetchall()]
            if not all(pattern.match(v.strip()) for v in vals):
                warnings.append(f"values look like {physical}s but are not ISO formatted; typed as string so Spark can load them")
                physical, logical = "string", "string"
                examples = [str(v) for v in vals[:3]]
        table_name = snake(name)
        while table_name in used:
            table_name += "_2"
        used.add(table_name)
        pii = bool(PII_NAMES.search(table_name)) or (
            physical == "string" and examples and (all(EMAIL.match(e) for e in examples) or all(PHONE.match(e) and sum(ch.isdigit() for ch in e) >= 7 for e in examples))
        )
        out_cols.append({
            "source_name": name,
            "name": table_name,
            "duckdb_type": duck_type,
            "physical_type": physical,
            "logical_type": logical,
            "nulls": nulls,
            "distinct": distinct,
            "examples": examples,
            "pii_hint": pii,
            "suggested_classification": "confidential" if pii else "internal",
            "suggested_required": rows > 0 and nulls == 0,
            "unique": rows > 0 and nulls == 0 and distinct == rows,
            "warnings": warnings,
        })
    keys = [c["name"] for c in out_cols if c["unique"]]
    if not keys:  # try pairs of required columns
        names = [c for c in out_cols if c["suggested_required"]]
        for i, a in enumerate(names):
            for b in names[i + 1:]:
                qa = '"' + a["source_name"].replace('"', '""') + '"'
                qb = '"' + b["source_name"].replace('"', '""') + '"'
                if con.execute(f"SELECT count(DISTINCT ({qa}, {qb})) FROM f").fetchone()[0] == rows:
                    keys.append([a["name"], b["name"]])
            if len(keys) >= 3:
                break
    return {
        "file": Path(path).name,
        "format": fmt,
        "options": options,
        "rows": rows,
        "columns": out_cols,
        "candidate_keys": keys,
    }


REQUIRED_ANSWERS = ("domain", "source", "dataset", "description", "owner", "steward", "support",
                    "load_type", "frequency", "latency")


def build(prof: dict, ans: dict, odcs_version: str) -> dict:
    missing = [k for k in REQUIRED_ANSWERS if not ans.get(k)]
    if missing:
        raise SystemExit(f"answers are missing: {', '.join(missing)}")
    domain, source, dataset = ans["domain"], ans["source"], ans["dataset"]
    name = f"{source}_{dataset}"
    pk = ans.get("primary_key") or []
    if isinstance(pk, str):
        pk = [pk]
    col_ans = ans.get("columns") or {}
    known = {c["name"] for c in prof["columns"]}
    unknown = sorted(set(col_ans) - known) + sorted(set(pk) - known)
    if unknown:
        raise SystemExit(f"answers name columns not in the profile: {', '.join(unknown)}")
    props, quality_rows = [], [{"type": "library", "metric": "rowCount", "mustBeGreaterThan": 0,
                                 "description": "Every file has at least one row."}]
    for c in prof["columns"]:
        a = col_ans.get(c["name"], {})
        is_pk = c["name"] in pk
        required = bool(a.get("required", c["suggested_required"])) or is_pk
        classification = a.get("classification", c["suggested_classification"])
        if not a.get("description"):
            raise SystemExit(f"answers.columns.{c['name']}.description is required")
        if classification in ("confidential", "restricted"):
            examples = a.get("examples") or [REDACTED]
        else:
            examples = a.get("examples") or c["examples"] or [REDACTED]
        p = {
            "name": c["name"],
            "logicalType": a.get("logical_type", c["logical_type"]),
            "physicalType": a.get("physical_type", c["physical_type"]),
            "required": required,
            "primaryKey": is_pk,
        }
        if is_pk:
            p["primaryKeyPosition"] = pk.index(c["name"]) + 1
        p.update({
            "unique": bool(is_pk and len(pk) == 1) or bool(a.get("unique", False)),
            "classification": classification,
            "description": a["description"],
            "examples": [str(e) for e in examples],
        })
        q = []
        if required:
            q.append({"type": "library", "metric": "nullValues", "mustBe": 0, "description": "Never null."})
        if is_pk and len(pk) == 1:
            q.append({"type": "library", "metric": "duplicateValues", "mustBe": 0, "description": "Unique in every file."})
        if q:
            p["quality"] = q
        if c["source_name"] != c["name"]:
            p["customProperties"] = [{"property": "sourceColumn", "value": c["source_name"]}]
        props.append(p)
    if len(pk) > 1:
        quality_rows.append({"type": "library", "metric": "duplicateValues", "mustBe": 0,
                             "arguments": {"properties": pk},
                             "description": f"({', '.join(pk)}) is unique in every file."})
    envs = ans.get("environments") or ["dev"]
    team = {"name": ans.get("team_name") or f"{domain}-data", "members": [
        {"username": ans["owner"], "role": "owner"},
        {"username": ans["steward"], "role": "steward"},
    ]}
    roles = []
    for env in envs:
        roles += [
            {"role": f"acl_{env}_{domain}_reader", "access": "read"},
            {"role": f"acl_{env}_{domain}_writer", "access": "write"},
        ]
    support = ans["support"] if isinstance(ans["support"], list) else [ans["support"]]
    file_options = dict(prof.get("options") or {})
    file_options.update(ans.get("file_options") or {})
    if prof["format"] == "csv":
        file_options.setdefault("header", "true")
    return {
        "apiVersion": odcs_version,
        "kind": "DataContract",
        "id": ans.get("id") or str(uuid.uuid4()),
        "name": name,
        "version": ans.get("version", "1.0.0"),
        "status": "draft",
        "domain": domain,
        "dataProduct": source,
        "description": {k: ans["description"][k] for k in ("purpose", "usage", "limitations")},
        "schema": [{
            "name": name,
            "physicalName": f"standard.{name}",
            "physicalType": "table",
            "logicalType": "object",
            "description": ans.get("table_description") or ans["description"]["purpose"],
            "quality": quality_rows,
            "properties": props,
        }],
        "servers": [{"server": env, "type": "databricks", "environment": env,
                     "catalog": f"{env}_{domain}", "schema": "standard"} for env in envs],
        "team": team,
        "roles": roles,
        "support": support,
        "slaProperties": [
            {"property": "frequency", "value": ans["frequency"]["value"], "unit": ans["frequency"]["unit"]},
            {"property": "latency", "value": ans["latency"]["value"], "unit": ans["latency"]["unit"]},
        ],
        "customProperties": [
            {"property": "landingPath", "value": f"/Volumes/${{env}}_{domain}/landing/files/{source}/{dataset}/"},
            {"property": "fileFormat", "value": prof["format"]},
            {"property": "fileOptions", "value": {str(k): str(v) for k, v in file_options.items()}},
            {"property": "loadType", "value": ans["load_type"]},
            {"property": "schemaEvolution", "value": ans.get("schema_evolution", "fail")},
        ],
    }


def to_yaml(doc: dict, header: str) -> str:
    import yaml

    class Dumper(yaml.SafeDumper):
        pass

    def str_repr(dumper, data):
        style = "|" if "\n" in data else None
        return dumper.represent_scalar("tag:yaml.org,2002:str", data, style=style)

    Dumper.add_representer(str, str_repr)
    return header + yaml.dump(doc, Dumper=Dumper, sort_keys=False, allow_unicode=True, width=100)


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("profile")
    p.add_argument("file")
    p.add_argument("--format", required=True, choices=["csv", "json", "parquet"])
    p.add_argument("--option", action="append", default=[], help="file option key=value (csv: header, delimiter, encoding)")
    w = sub.add_parser("write")
    w.add_argument("--profile", required=True)
    w.add_argument("--answers", required=True)
    w.add_argument("--out", required=True)
    w.add_argument("--rules", required=True, help="the datasets repo's src/ (standard_ingest.contract)")
    w.add_argument("--force", action="store_true", help="overwrite an existing contract")
    args = ap.parse_args(argv)

    if args.cmd == "profile":
        opts = dict(o.split("=", 1) for o in args.option)
        json.dump(profile(args.file, args.format, opts), sys.stdout, indent=2, default=str)
        print()
        return 0

    sys.path.insert(0, str(Path(args.rules).resolve()))
    from standard_ingest import contract as rules

    prof = json.loads(Path(args.profile).read_text())
    ans = json.loads(Path(args.answers).read_text())
    doc = build(prof, ans, rules.ODCS_VERSION)
    errs = rules.validate(doc)
    try:
        errs = rules.schema_errors(doc) + errs
    except ImportError:
        print("note: jsonschema not installed -- ODCS schema check skipped (CI runs it)", file=sys.stderr)
    if errs:
        print("The contract does not pass; nothing written:", file=sys.stderr)
        for e in errs:
            print(f"  - {e}", file=sys.stderr)
        return 1
    out = Path(args.out)
    if out.exists() and not args.force:
        print(f"{out} exists: change it through a pull request (bump version), or pass --force", file=sys.stderr)
        return 1
    out.parent.mkdir(parents=True, exist_ok=True)
    header = (
        f"# Data contract for {doc['name']} (standard dataset, domain {doc['domain']}).\n"
        f"# Drafted by the accelerator's draft-data-contract from {prof['file']} ({prof['rows']} rows).\n"
        "# Rules: docs/dataset-standard.md. Change it only through a pull request.\n"
    )
    out.write_text(to_yaml(doc, header), encoding="utf-8")
    print(f"wrote {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
