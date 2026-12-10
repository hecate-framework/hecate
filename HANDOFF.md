# Handoff

- roadmap_item: base images pinned by digest (owner go-ahead 2026-12-10, from the Scorecard findings of the Phase 3 gate)
- status: waiting-ci
- lock_until: 2026-12-10T07:37:25Z
- last_update: 2026-12-10T06:07:25Z

## Done

- Dockerfiles of docker/ (4) start from a digest-pinned `base` stage; release.yml images pinned (docker run lines and the install matrix `pin`); Dependabot docker ecosystem; docker/README.md "Base image pins"; changelog; roadmap item ticked.

## Next steps

1. Wait for CI. The Docker images could not be built locally (no daemon): check that `docker.yml`/CI builds them, and that the install matrix of release.yml still resolves `IMAGE` with the digest (first release run).
2. Confirm that Dependabot reads `Dockerfile.alpine`/`Dockerfile.debian` (first weekly run).
3. Then delete this file and mark the pull request ready for the owner's review.

## Decisions taken (and where they are recorded)

- Pin the manifest-list digest, one `base` stage per Dockerfile; rolling fedora:latest and archlinux:base unpinned (release.yml header comment).

## Doubts and questions for the owner

- None.

## Commands to re-run

```sh
lua tools/run.lua check-docker
lua tools/run.lua check-workflows
```
