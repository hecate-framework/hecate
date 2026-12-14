<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `http`, `kernel`: a response helper that sends a file named by untrusted input from inside a root (OQ-168 option 3), and the same rule for the names written into an archive (first item of Phase 4)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-14T22:38:46Z
- last_update: 2026-12-14T21:08:46Z

## Done

## Next steps

1. Read docs/architecture/http-and-routing.md and OQ-168; design the helper (tests first).

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
