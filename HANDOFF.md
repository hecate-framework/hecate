# Handoff

- roadmap_item: **Phase 3 gate**: verification of the phase, as described in [Phase gates](docs/roadmap.md#phase-gates).
- status: in-progress
- lock_until: 2026-12-09T22:24:12Z
- last_update: 2026-12-09T20:54:12Z

## Done

- Claimed the gate after the merge of #294 (the last open Phase 3 item, publication of the rocks, is ticked).

- Check 2 (partial, 2026-12-09, Linux): 22 static and gen gates pass (`check-links` only flagged the HANDOFF anchor, fixed); `typecheck` ok;
  native builds net, json, doc, http ok; `lua tools/run.lua test`: 3866 tests, 3862 passed, 4 errored (all `digest` rock: github.com
  archive download blocked by the cloud allowlist, domain needed: `github.com` for `luarocks install digest`; CI installs it).
- Defect found and fixed: nightly `coverage` job lacked the `digest` rock (failed 2026-12-09, 4 errored) (commit `fix(ci)`).
- Latest `main` CI (4f06566) was still in progress at the check; re-read it.

## Next steps

1. Check 1, completeness: list every ticked item of Phase 3 and collect evidence (code, tests, docs, changelog).
2. Check 2 rest: examples (`check-examples` passes), benchmark scenarios, CI of `main` on three platforms, `hecate` CLI end to end.
3. Owner asked (2026-12-09) to address the GitHub "Security" and "Quality" items in this gate: the session cannot read code scanning,
   Dependabot or secret scanning alerts (403); ask the owner to paste them, then triage each (fix or defer).
4. Check 3, coherence; check 4, safe content (OQ-111, canary test); check 5, open questions (OQ-18, OQ-45).
4. Write `docs/reviews/phase-3.md`, triage minors, open or update the `needs-decision` issue, tick the gate only if no gap is open.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
