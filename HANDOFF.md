<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Phase 4 gate: verification of the phase (with the OQ-193 and OQ-197 points)
- status: in-progress
- lock_until: 2027-01-01T22:46:16Z
- last_update: 2027-01-01T20:30:10Z

## Done

- The five checks, the fixes and the report `docs/reviews/phase-4.md`.

## Next steps

1. Owner (2027-01-01): OQ-205 accepted; the ORM must write typed attributes (OQ-204), being built; redo the coherence check in depth.
2. Apply the answers still open (OQ-206: ADR 0026 and ADR 0011; OQ-208; OQ-185); then tick the gate, update the root `CLAUDE.md`
   status sentence if the owner agrees, delete this file and mark the pull request ready.

## Decisions taken (and where they are recorded)

- Deferrals: Phase 5 items of `docs/roadmap.md`; limits: OQ-207.

## Doubts and questions for the owner

- `dump.rdb` (a local Redis snapshot, test keys only) was committed in 5bf5406 and removed in aa8c684. Squash-merge to
  keep it out of `main`.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
