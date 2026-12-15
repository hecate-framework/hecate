<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `sql`: driver interfaces, connection pool, transactions and savepoints, type mapping, instrumentation (+ database fixtures of `hecate.test`)
- status: in-progress
- lock_until: 2026-12-15T14:19:03Z
- last_update: 2026-12-15T12:49:03Z

## Done

- Step 5a: type mapping value classes `sql.Decimal`, `sql.Date`, `sql.Timestamp`, `sql.Uuid` and the `sql.TypeMap` registry (decode by type name, encode by class). 64 tests green, typecheck/lint/boundaries ok.
- Step 4: `sql.FakeDriver` (in-memory, scripted responses, records statements and parameters) and `sql.conformance.add(case, {make_driver, target})` (interfaces, close twice, prepare, transactions, savepoints, pool). 59 tests green, typecheck/lint ok.
- Step 3: `sql.Pool` (acquire deadline -> `PoolTimeoutError`, health check/`ping`, max lifetime, idle time, `reset` on return, discard after non-database failure or cancellation, `with`, `close`, `stats`). 9 tests green, typecheck/lint ok.
- Step 2: `sql.transaction(connection, fn, options)` (BEGIN/COMMIT/ROLLBACK, nested = savepoints, isolation, read-only, named savepoints) and `sql.Instrumentation` (debug log event, slow-query warning, counters, hook; parameters never logged). 40 tests green, typecheck, lint, boundaries ok. `connection:transaction(fn)` on real connections will delegate to `sql.transaction` (done with the fake driver, step 4).
- Step 1: errors + SQLSTATE mapping, URLs, placeholders, `ResultSet`, `NULL`, interfaces (unit tests green, typecheck ok). OQ-178 / issue #333 recorded.

## Next steps

3. Step 5b: database fixtures of `hecate.test` (transaction per test, schema per worker).
4. Step 6: translators `hecate.sql.dialect.<name>` and `connection:execute(expression)`: depends on `hecate.query` (PR #324, not merged yet); do it once `query` is on `main`, or stack on it.
5. README, website pages (EN + FR), CHANGELOG, tick the roadmap.

## Decisions taken (and where they are recorded)

- Placeholder syntax: both `$1` (positional) and `:name` (named) accepted, not mixed in one statement; to be confirmed (OQ-178, #333).

## Doubts and questions for the owner

- `query` (PR #324) is unmerged, and the translators depend on it.

## Commands to re-run

```sh
eval "$(luarocks path)"; lua tools/run.lua build-native json   # once: tests need luv on the path and the json native module
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
