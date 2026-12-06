<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Download page of the website (owner request of 2026-12-05; docs/roadmap.md, Phase 3)
- status: in-progress
- lock_until: 2026-12-06T15:29:00Z
- last_update: 2026-12-06T13:59:00Z

## Done

- Claimed the item (branch and draft pull request).

## Next steps

1. Read the release automation item (asset names, release notes), `website/user/en/guide/start/install-hecate.md` and the website builder; decide where the page lives and how fake release data is fed.
2. Build the preview from a fake-releases fixture (several versions, one pre-release, every platform), tests first; submit to the owner.
3. Real data source (GitHub releases API), French version, CHANGELOG, roadmap.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
