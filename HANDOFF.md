<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`, `test`: the tests of `serve.lua` (`serve_test.lua`) order events with real sleeps; drive them with the virtual clock
- status: waiting-ci            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-03T23:30:00Z
- last_update: 2026-12-03T21:55:00Z

## Done

- `serve_test.lua` runs on `reactor.Reactor({ clock = "virtual" })`; 13/13 pass locally (luv built under `spikes/`), changelog, roadmap ticked. Lint, typecheck ok.

## Next steps

1. When CI is green on the three platforms: delete HANDOFF.md, mark the PR ready, ask the owner for review.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals
lua tools/run.lua typecheck
```
