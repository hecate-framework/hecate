<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Phase 4, `examples/crud` and driver integration tests (pull request #380)
- status: in-progress
- lock_until: 2026-12-31T11:00:00Z
- last_update: 2026-12-31T09:30:00Z

## Done

## Next steps

1. Merge `main`: it has the fix (6043917) for the SQLite timing test that failed on macOS.
2. Wait for CI to be green, delete this file.

## Commands to re-run

```sh
lua tools/run.lua setup-luals
lua tools/run.lua typecheck
```
