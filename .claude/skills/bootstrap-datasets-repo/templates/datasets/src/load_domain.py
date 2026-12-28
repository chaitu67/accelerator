"""Job entry point: load every waiting file for one domain's contracts.

    load_domain.py --contracts <dir with the domain's *.odcs.yaml> --env <dev|stg|prod> --src <src dir>

The job (resources/<domain>.job.yml, written by deploy-data-contract) passes the bundle's
synced paths. Raises when any file was rejected, so the run is marked failed and alerts fire; the
good files are still loaded. Never calls sys.exit(): a serverless Python task runs in an IPython
kernel, which reports even sys.exit(0) as a failure.
"""
import argparse
import sys


def main() -> list:
    ap = argparse.ArgumentParser()
    ap.add_argument("--contracts", required=True)
    ap.add_argument("--env", required=True, choices=["dev", "stg", "prod"])
    ap.add_argument("--src", required=True, help="the bundle's src/ folder, put on sys.path")
    args = ap.parse_args()
    sys.path.insert(0, args.src)

    from pyspark.sql import SparkSession

    from standard_ingest.loader import run_domain

    spark = SparkSession.builder.getOrCreate()
    outcomes = run_domain(spark, args.contracts, args.env)
    for o in outcomes:
        print(f"{o.status:9} {o.dataset:30} rows={o.rows:<8} {o.file}" + (f"  -- {o.reason}" if o.reason else ""))
    rejected = [o for o in outcomes if o.status == "rejected"]
    print(f"{len(outcomes) - len(rejected)} loaded, {len(rejected)} rejected")
    return rejected


if __name__ == "__main__":
    rejected_files = main()
    if rejected_files:
        raise RuntimeError(
            f"{len(rejected_files)} file(s) rejected and moved to _rejected/ (reasons in the output above, "
            "next to each file, and in <catalog>.landing.load_log)"
        )
