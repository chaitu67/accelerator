# Smoke fixtures

After every deploy to `dev`, `scripts/smoke.sh dev` lands each file here in the real landing
volume and checks where the loader put it:

```
tests/smoke/<domain>/<source>/<dataset>/loaded/<file>     must load (moved to _archive/)
tests/smoke/<domain>/<source>/<dataset>/rejected/<file>   must be rejected (moved to _rejected/, with a reason)
```

Files are landed as `smoke_<run id>_<file>`, so runs never collide.

- **`loaded` rows are real rows** in the dev table. Keep them fictional and idempotent: one
  sentinel key (e.g. `C-9999`) that a `merge` load rewrites in place each run.
- **A `rejected` fixture fails that loader run on purpose**, so a failed run right after a deploy
  is expected; the smoke result is what counts.
- Give each dataset one of each when its contract is first deployed (`deploy-data-contract`).
