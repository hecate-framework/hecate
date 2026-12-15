<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Docker image `hecateframework/dev` (debian only; spec: versioning-and-distribution.md#docker-images, owner, 2026-12-01)
- status: in-progress
- lock_until: 2026-12-15T11:10:59Z
- last_update: 2026-12-15T09:40:59Z

## Done

## Next steps

1. Read the spec (versioning-and-distribution.md#docker-images), `docker/build/Dockerfile.debian`, `check-docker` task and `docker.yml`.
2. `docker/dev/Dockerfile.debian` (FROM build: LuaLS pinned + sha256, debugging tools; no formatter, OQ-3), `bake.hcl` target, `check-docker` coverage.
3. `docker.yml` build/push of `dev`; compose dev file may use it; README, website pages (EN + FR), CHANGELOG, tick roadmap.

## Decisions taken (and where they are recorded)

- No formatter in the image: OQ-3 is resolved with "no formatter until one supports Lua 5.5"; the README says so.

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
lua tools/run.lua check-docker
```
