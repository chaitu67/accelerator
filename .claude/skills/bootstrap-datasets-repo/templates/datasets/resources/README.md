# Bundle resources

One `<domain>.job.yml` per domain: a serverless job, triggered when a file arrives in the
domain's landing volume, that runs `src/load_domain.py` for the domain's contracts. The
accelerator's `deploy-data-contract` skill writes these files; `databricks.yml` includes every
`resources/*.yml`.
