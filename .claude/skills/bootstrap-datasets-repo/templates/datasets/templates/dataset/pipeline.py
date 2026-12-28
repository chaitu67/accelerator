"""Loader entrypoint for the standard dataset in this folder.

Every dataset's pipeline.py is this same file (templates/dataset/pipeline.py, copied by the
accelerator's deploy-data-contract; tests/test_datasets.py keeps them identical). It holds no
logic: the shared framework in src/standard_ingest/ loads the data, as contract.odcs.yaml next to
this file says. The job (job.yml next to this file) passes:

    --contract <this folder>/contract.odcs.yaml --env <dev|stg|prod> --src <bundle src/>
"""
import sys

if __name__ == "__main__":
    sys.path.insert(0, sys.argv[sys.argv.index("--src") + 1])
    from standard_ingest.pipeline import run_job

    run_job(sys.argv[1:])
