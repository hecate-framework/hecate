<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `sql`: driver interfaces, connection pool, transactions and savepoints, type mapping, instrumentation (+ database fixtures of `hecate.test`)
- status: in-progress
- lock_until: 2026-12-21T12:55:00Z
- last_update: 2026-12-21T11:25:00Z

## Done

- Step 9 (2026-12-21): contract of inline constants: golden hostile strings for the five dialects, booleans, locale-independent numbers, `??` of raw default and check (`constants_contract_test.lua`, 15 tests, all passed against the existing code); README, guide (en, fr stamped), rockspec module `hecate.sql.evaluator`.

- Step 8 (2026-12-21): requirements 1, 3 and 4 of the roadmap: `hecate.sql.evaluator` (`SqlEvaluator`, `SqlPlan`) passing the conformance suite for five dialects (adapter in `evaluator_test.lua`, OQ-187, issue #360); type limits per dialect (`type_limit`) and `transactional_ddl` in the descriptor (`sql.dialect.describe`). typecheck, lint, boundaries ok; 176 sql tests pass.

- Everything of the previous handoff (steps 1 to 7: errors, pool, transactions, type mapping, fixtures, fake driver, translators for five dialects, docs, examples).
- Merged `main` (PR #324 `query` is in); ported the translators, tests, example and guides to the merged `query` API (`query.from`, namespaces, `statement:check()` first, `covers_all`, no `if_not_exists`). All gates ok. A concurrent session pushed the same port; its version was merged away, this one kept.

## Next steps

1. Optional: api-reviewer and security-reviewer passes (pkg-sql review of steps 8-9 done, low findings fixed).
2. Check CI on the three platforms; then tick the roadmap item, delete this file, mark the PR ready.

## Decisions taken

- `create_index` has no `IF NOT EXISTS` any more (OQ-176); OQ-180 text amended.

## Commands

`eval "$(luarocks path)"`, `lua tools/run.lua build-native json`, `lua tools/run.lua setup-luals`, `lua packages/cli/bin/hecate.lua test packages/sql/tests packages/query/tests`, `lua tools/run.lua typecheck`.
