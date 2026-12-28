# Contracts

One ODCS v3 contract per standard dataset, at `contracts/<domain>/<source>_<dataset>.odcs.yaml`.
Write them with the accelerator's `draft-data-contract` skill, not by hand, and change them only
through a pull request (see `docs/dataset-standard.md`, section 5, for version bumps).
`scripts/check_contracts.py` lints every file here in CI.
