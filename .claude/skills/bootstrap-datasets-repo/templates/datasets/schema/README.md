# ODCS JSON schema

`odcs-json-schema-v3.2.0.json` is the published JSON schema of the
[Open Data Contract Standard](https://github.com/bitol-io/open-data-contract-standard) v3.2.0,
copied unchanged from that repository's `schema/` folder. It is licensed under the Apache
License 2.0 by the Bitol project (Linux Foundation AI & Data). `scripts/check_contracts.py`
validates every contract against it; the version is pinned with `ODCS_VERSION` in
`src/standard_ingest/contract.py`.
