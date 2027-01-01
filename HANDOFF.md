<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Phase 4 gate: verification of the phase (with the OQ-193 and OQ-197 points)
- status: in-progress
- lock_until: 2027-01-01T19:29:36Z
- last_update: 2027-01-01T17:59:36Z

## Done

## Next steps

1. Check 2 (it works): static gates, typecheck, native builds, tests, examples, integration against the databases, CI of `main`.
2. Check 1 (completeness): each ticked item of Phase 4 against its evidence; complexity blocks (ADR 0035) of every public function of the phase; `/review-package` on the packages of the phase.
3. OQ-193 measurements (`core.Date`, `core.Timestamp`, row copy of `sql.ResultSet`); OQ-197 (has `sqlx` released its pull request 4553?).
4. Check 3 (coherence) and check 4 (safe content, OQ-111).
5. Check 5 (open questions, among them OQ-70 and OQ-185), verdict, `needs-decision` issue.

The report is `docs/reviews/phase-4.md`, written row by row.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- #389 ("relay is idle") is stale since #382 merged; this pull request closes it.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
