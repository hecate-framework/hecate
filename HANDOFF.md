<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `sql`: driver interfaces, connection pool, transactions and savepoints, type mapping, instrumentation (+ database fixtures of `hecate.test`)
- status: in-progress
- lock_until: 2026-12-21T09:29:46Z
- last_update: 2026-12-21T07:59:46Z

## Done

- Everything of the previous handoff (steps 1 to 7: errors, pool, transactions, type mapping, fixtures, fake driver, translators for five dialects, docs, examples).
- Merged `main` (PR #324 `query` is in); ported the translators, tests, example and guides to the merged `query` API (`query.from`, namespaces, `statement:check()` first, `covers_all`, no `if_not_exists`). All gates ok. A concurrent session pushed the same port; its version was merged away, this one kept.

## Next steps

The roadmap item gained requirements on 2026-12-20 (`docs/roadmap.md`, "Also (from the `query` item ...)"). Verify each against the code, implement what is missing, test first:

1. Each dialect enforces its type limits (decimal precision, `varchar` length) and reports them in its descriptor; dialect-specific types may be offered.
2. Contract of inline `constant` nodes in definitions (quote doubled, backslash per dialect, locale-independent numbers, booleans per dialect, `??` of a raw default or check) with a golden test of hostile strings per dialect.
3. The translators implement `hecate.query.Evaluator` (return `Plan`) and run `hecate.query.evaluator_conformance` in their tests (ADR 0036). Not done at all.
4. The descriptor reports transactional DDL.
5. Then tick the roadmap item, delete this file, mark the PR ready.

## Decisions taken

- `create_index` has no `IF NOT EXISTS` any more (OQ-176); OQ-180 text amended.

## Commands

`eval "$(luarocks path)"`, `lua tools/run.lua build-native json`, `lua tools/run.lua setup-luals`, `lua packages/cli/bin/hecate.lua test packages/sql/tests packages/query/tests`, `lua tools/run.lua typecheck`.
