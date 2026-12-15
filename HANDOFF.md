<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Docker image `hecateframework/dev` (debian only; spec: versioning-and-distribution.md#docker-images, owner, 2026-12-01)
- status: in-progress
- lock_until: 2026-12-15T11:10:59Z
- last_update: 2026-12-15T09:40:59Z

## Done

- Dockerfile.debian of dev, bake target, docker.yml (matrix, smoke test, push, manifest), README, spec line, guide EN+FR, CHANGELOG, roadmap ticked. `check-docker`, translations, changelog, links ok. The image cannot be built in this session (no Docker daemon); `docker.yml` builds it on this PR.

## Next steps

1. Read the CI of this PR (docker.yml only runs static rules on PRs); then mark ready for review and ask the owner.

## Decisions taken (and where they are recorded)

- No formatter in the image: OQ-3 is resolved with "no formatter until one supports Lua 5.5"; the README says so.

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
lua tools/run.lua check-docker
```
