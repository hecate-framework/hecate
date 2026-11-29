<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `core`, `doc`, `config`, `cli`: one shared sandbox for Lua files that only describe data (owner decision of 2026-11-22).
- status: waiting-ci
- lock_until: 2026-11-29T23:17:14Z
- last_update: 2026-11-29T21:41:27Z

## Done

- Core module, tests, doc/cli/config switched, docs, changelog, roadmap ticked (this commit). Local: core and config tests, lint, typecheck pass; doc and cli tests need native/luv not built here (CI decides).

## Next steps

1. Read CI on the three platforms; fix failures (doc, cli suites).
2. When green: delete HANDOFF.md, mark ready for review, ask the owner for review in a comment.

## Decisions taken (and where they are recorded)

- ADR 0009 is Accepted: not edited; pointers added in configuration.md and READMEs (roadmap item notes it).

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
lua tools/run.lua test core
```
