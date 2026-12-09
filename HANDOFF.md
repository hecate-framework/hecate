# Handoff

- roadmap_item: **Phase 3 gate**: verification of the phase, as described in [Phase gates](docs/roadmap.md#phase-gates).
- status: in-progress
- lock_until: 2026-12-09T22:03:49Z
- last_update: 2026-12-09T20:33:49Z

## Done

- Claimed the gate after the merge of #294 (the last open Phase 3 item, publication of the rocks, is ticked).

## Next steps

1. Check 1, completeness: list every ticked item of Phase 3 and collect evidence (code, tests, docs, changelog).
2. Check 2, it works: `lua tools/run.lua --list` gates, native builds, tests, examples, CI of latest main.
3. Check 3, coherence; check 4, safe content (OQ-111, canary test); check 5, open questions (OQ-18, OQ-45).
4. Write `docs/reviews/phase-3.md`, triage minors, open or update the `needs-decision` issue, tick the gate only if no gap is open.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
