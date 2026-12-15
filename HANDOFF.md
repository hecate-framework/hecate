<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `query`: relational-algebra query builder, dialects.
- status: waiting-ci
- lock_until: 2026-12-15T06:42:09Z
- last_update: 2026-12-15T05:12:09Z

## Done

- Claimed the item. The `sql` item above it depends on `query` (README, `overview.md`: `sql --> query`), which has no code yet, while `query` depends on `core` only. So `query` is the first startable item; `sql` follows.

- Step 1 (core tree: relation, attributes, expressions, selection/projection/ordering/limit/offset/distinct, raw, errors, README, changelog, OQ-173 with issue #325); gates green.
- Step 2 (joins, set operators, aggregates, grouping, having, sub-queries, renamed queries, CTE; OQ-174, issue #326); gates green, 84 tests.
- Step 3 (insert/update/delete/returning, `query.default`; OQ-175, issue #327); gates green, 114 tests.
- Step 4 (database-schema DDL API, portable types; OQ-176, issue #328); gates green, 140 tests.

- Docs: `website/user/{en,fr}/reference/query-builder.md`, glossary rows, `query` added to the generated reference list.
- Reviews (api-reviewer, security-reviewer): plain defects fixed (tuple, `constant` node for DDL, redacted `tostring`, name/size limits, `query.nodes`); owner points in OQ-177 (issue #329); 166 tests.

## Next steps

1. Read CI of the pull request on the three platforms; fix failures (note: `lua tools/run.lua test doc` showed failures before and after this work in the cloud session; compare with `main` CI).
2. When CI is green: run `/review-package` leftovers if any (terminology-reviewer, test-engineer not run), tick the roadmap item, delete HANDOFF.md, mark ready, comment asking for review. Never merge.

## Decisions taken (and where they are recorded)

- `query` before `sql`, because of the dependency (this file).
- OQ-177: points left to the owner after review (issue #329).
- OQ-176: DDL choices (issue #328); note the inline-literal exception to "parameters always bound".
- OQ-175: step 3 choices (issue #327); the `sql` translators must refuse an insert without source and an update or delete without scope.
- OQ-174: ten choices of step 2 (issue #326).
- OQ-173: eight conservative choices of the tree (docs/open-questions.md, issue #325).

## Doubts and questions for the owner

none yet

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
