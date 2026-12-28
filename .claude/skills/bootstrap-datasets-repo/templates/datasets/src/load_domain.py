"""Job entry point: load every waiting file for one domain's contracts.

    load_domain.py --contracts <dir with the domain's *.odcs.yaml> --env <dev|stg|prod> --src <src dir>

The job (resources/<domain>.job.yml, written by deploy-data-contract) passes the bundle's
synced paths. Exits non-zero when any file was rejected, so the run is marked failed and alerts
fire; the good files are still loaded.
"""
import argparse
import sys


def main() -> int:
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
    return 1 if rejected else 0


if __name__ == "__main__":
    sys.exit(main())
