<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `sql`: driver interfaces, connection pool, transactions and savepoints, type mapping, instrumentation (+ database fixtures of `hecate.test`)
- status: in-progress
- lock_until: 2026-12-15T08:06:29Z
- last_update: 2026-12-15T06:36:29Z

## Done

## Next steps

1. Step 1: error hierarchy (`DatabaseError` and subclasses, SQLSTATE mapping), connection URLs, placeholders (`$n` / `:name` to driver style), `ResultSet`, `NULL` sentinel, interfaces `Driver`, `Connection`, `Statement`, `Transaction`, `Pool`.
2. Step 2: transactions and savepoints (`<close>`, rollback on error), instrumentation (log event, timing, slow-query threshold).
3. Step 3: pool (deadline, health check, lifetime, idle time, reset on return, cancellation safety).
4. Step 4: in-memory fake driver + conformance suite every driver must pass.
5. Step 5: type mapping value classes; database fixtures of `hecate.test` (transaction per test, schema per worker).
6. Step 6: translators `hecate.sql.dialect.<name>` and `connection:execute(expression)`: depends on `hecate.query` (PR #324, not merged yet); do it once `query` is on `main`, or stack on it.
7. README, website pages (EN + FR), CHANGELOG, tick the roadmap.

## Decisions taken (and where they are recorded)

- Placeholder syntax: both `$1` (positional) and `:name` (named) accepted, not mixed in one statement; to be confirmed (OQ-178, to add in step 1).

## Doubts and questions for the owner

- `query` (PR #324) is unmerged, and the translators depend on it.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
