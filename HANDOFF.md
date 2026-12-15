<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Spike OQ-18 (Data Mapper versus Active Record prototypes; owner decision of 2026-12-10: it runs here, first, and the owner decides on its report), report submitted to the owner before any `orm` work.
- status: in-progress
- lock_until: 2026-12-15T02:11:17Z
- last_update: 2026-12-15T00:41:17Z

## Done

## Next steps

1. Read ADR 0011, orm architecture spec, hecate.core object model; check whether PostgreSQL is available in the cloud session (else SQLite or an in-memory fake driver, say so in the report).
2. Prototype Data Mapper + Unit of Work (two entities, one association, a transaction) under spikes/OQ-18/.
3. Prototype Active Record on the same domain.
4. Measure: queries issued, allocations, readability, testability, fit with core and reactor.
5. Write docs/spikes/OQ-18-orm-pattern.md with recommendation; link from open-questions.md. Do not accept ADR 0011.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
