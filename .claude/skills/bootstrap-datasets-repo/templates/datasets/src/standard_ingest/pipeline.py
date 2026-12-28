"""The one pipeline every standard dataset runs: its contract in, its table loaded.

Each datasets/<domain>/<table>/pipeline.py is the same thin entrypoint (templates/dataset/
pipeline.py) that calls run_job() here; its job (job.yml next to it) passes:

    --contract <dataset folder>/contract.odcs.yaml --env <dev|stg|prod> --src <bundle src/>

run_job() loads every file waiting in that dataset's landing folder (standard_ingest.loader).
It raises when any file was rejected, so the run is marked failed and alerts fire; the good
files are still loaded. It never calls sys.exit(): a serverless Python task runs in an IPython
kernel, which reports even sys.exit(0) as a failure.
"""
from __future__ import annotations

import argparse
from pathlib import Path

from standard_ingest.contract import load, to_spec


def run(spark, contract: str | Path, env: str) -> list:
    """Load one dataset. A deprecated or retired contract loads nothing."""
    doc = load(contract)
    if doc.get("status") in ("deprecated", "retired"):
        print(f"{doc.get('name')}: contract is {doc['status']}; nothing loaded")
        return []
    from standard_ingest.loader import load_dataset  # Spark only from here on

    return load_dataset(spark, to_spec(doc, env))


def run_job(argv: list[str]) -> None:
    ap = argparse.ArgumentParser(prog="pipeline.py")
    ap.add_argument("--contract", required=True, help="the dataset's contract.odcs.yaml")
    ap.add_argument("--env", required=True, choices=["dev", "stg", "prod"])
    ap.add_argument("--src", required=True, help="the bundle's src/ folder (already on sys.path)")
    args = ap.parse_args(argv)

    from pyspark.sql import SparkSession

    outcomes = run(SparkSession.builder.getOrCreate(), args.contract, args.env)
    for o in outcomes:
        print(f"{o.status:9} rows={o.rows:<8} {o.file}" + (f"  -- {o.reason}" if o.reason else ""))
    rejected = [o for o in outcomes if o.status == "rejected"]
    print(f"{len(outcomes) - len(rejected)} loaded, {len(rejected)} rejected")
    if rejected:
        raise RuntimeError(
            f"{len(rejected)} file(s) rejected and moved to _rejected/ (reasons in the output above, "
            "next to each file, and in <catalog>.landing.load_log)"
        )
