<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `sql`: driver interfaces, connection pool, transactions and savepoints, type mapping, instrumentation (+ database fixtures of `hecate.test`)
- status: in-progress
- lock_until: 2026-12-16T11:11:10Z
- last_update: 2026-12-16T09:41:10Z

## Done

- CI fix: `gen-catalogue --check` failed on Linux (packages/README.md out of date); regenerated with `gen-catalogue`.

- CI fix: `check-annotations` (19 problems: module class of `conformance`, dialect fields, `init`/`close` of fakes and `Handle`) fixed with annotations only. check-annotations, typecheck, lint, 161 sql tests ok.

- CI fix: `query.version` was `0.1.0rc8` (check-versions failed on Linux); set to `0.1.0`. check-versions, typecheck, lint ok.

- Step 6b: dialects `mysql`, `mariadb`, `sqlite`, `sqlserver` (golden + hostile-name/string tests), `Statement_` renamed `TranslatedStatement`, guide section and example `hecate.sql.translate`, OQ-180 (conservative choices, no mirror issue yet). 161 tests green; typecheck, lint, check-examples, check-docs-examples, check-translations ok.

- Step 6a: translator core (`translator.lua`), `hecate.sql.dialect.postgresql`, `dialect.translate/run`, `FakeConnection:execute(node)`, `TranslationError`. 105 tests green (needs `eval "$(luarocks path)"` and `build-native json`), typecheck ok. Doubts: OQ-179.

- Stacked on `query`: merged `origin/claude/relay-query` (PR #324, not yet on `main`) into this branch (conflicts in CHANGELOG and open-questions resolved, both sides kept). When #324 merges, merging `main` here leaves no extra diff.

- Step 7 (docs part): README with API summary, guide page `use-sql.md` (EN + FR, `order: 11`), examples `hecate.sql.transaction` and `hecate.sql.parse_url` with `examples_test.lua`, CHANGELOG. 72 tests green; typecheck, lint, check-links, check-docs-examples, check-changelog, check-translations ok. Index pages of `handle-real-traffic` not edited, to avoid a conflict with PR #332 (redis); link the page there once one of them is merged.
- Step 5b: `sql.fixture` (`transactional(case, {connect})`: BEGIN before `set_up`, ROLLBACK after `tear_down`, connection released; `worker_schema`, `create_worker_schema`) and `transaction.open`; rockspec modules completed. 71 tests green, typecheck/lint/boundaries/rockspecs ok.
- Step 5a: type mapping value classes `sql.Decimal`, `sql.Date`, `sql.Timestamp`, `sql.Uuid` and the `sql.TypeMap` registry (decode by type name, encode by class). 64 tests green, typecheck/lint/boundaries ok.
- Step 4: `sql.FakeDriver` (in-memory, scripted responses, records statements and parameters) and `sql.conformance.add(case, {make_driver, target})` (interfaces, close twice, prepare, transactions, savepoints, pool). 59 tests green, typecheck/lint ok.
- Step 3: `sql.Pool` (acquire deadline -> `PoolTimeoutError`, health check/`ping`, max lifetime, idle time, `reset` on return, discard after non-database failure or cancellation, `with`, `close`, `stats`). 9 tests green, typecheck/lint ok.
- Step 2: `sql.transaction(connection, fn, options)` (BEGIN/COMMIT/ROLLBACK, nested = savepoints, isolation, read-only, named savepoints) and `sql.Instrumentation` (debug log event, slow-query warning, counters, hook; parameters never logged). 40 tests green, typecheck, lint, boundaries ok. `connection:transaction(fn)` on real connections will delegate to `sql.transaction` (done with the fake driver, step 4).
- Step 1: errors + SQLSTATE mapping, URLs, placeholders, `ResultSet`, `NULL`, interfaces (unit tests green, typecheck ok). OQ-178 / issue #333 recorded.

## Next steps

1. Real drivers call `sql.dialect.run` (with each driver item). Roadmap tick and the link in `handle-real-traffic/index.md` (EN + FR) once a driver is merged (OQ-180 is issue #344).

## Decisions taken (and where they are recorded)

- Placeholder syntax: both `$1` (positional) and `:name` (named) accepted, not mixed in one statement; to be confirmed (OQ-178, #333).

## Doubts and questions for the owner

- `worker_schema` takes the worker id from the caller: the reactor exposes no own-process-id call. Add one (`reactor.process_id()`) so the default can be the pid?
- `query` (PR #324) is unmerged, and the translators depend on it.

## Commands to re-run

```sh
eval "$(luarocks path)"; lua tools/run.lua build-native json   # once: tests need luv on the path and the json native module
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
