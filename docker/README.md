# Docker images

Specification: [docs/architecture/versioning-and-distribution.md](../docs/architecture/versioning-and-distribution.md#docker-images).
Built from Phase 3 by `docker.yml`. **Status:** `runtime` and `build` (debian, alpine) are written and checked by `lua tools/run.lua check-docker`. An image is the `hecate` executable of a release (it embeds Lua, LuaRocks and libuv) on a base image with the system CA certificates, `build` adding a C toolchain; no rock is installed (the framework is a dependency of the application, installed by `hecate install`). The Dockerfiles download the executable from the release, so **they cannot be built until the first release is published**: `docker.yml` builds them when a release is published and by hand. arm64 needs the Linux aarch64 executable of the release workflow. `dev` (debian only) is written the same way: the build image plus LuaLS (the pin of `ci.yml`, checksum verified per architecture) and debugging tools (gdb, strace, lsof, jq); no formatter, none supports Lua 5.5 yet (OQ-3).

| Image | Purpose | Base variants |
|---|---|---|
| `hecateframework/runtime` | run applications: the `hecate` executable (it embeds Lua 5.5, LuaRocks and libuv), CA certificates, non-root user | `debian` (slim, default), `alpine` |
| `hecateframework/build` | build stage: runtime + a C toolchain (compilers, CMake, git), to install the rocks that compile | `debian`, `alpine` |
| `hecateframework/dev` | dev containers: build + LuaLS, debugging tools (no formatter until one supports Lua 5.5, OQ-3) | `debian` |

Tags: `<version>-lua<lua line>-<variant>` (e.g. `0.3.0-lua5.5-debian`), `<major.minor>`,
`latest` → debian. Architectures: `linux/amd64`, `linux/arm64`.

Requirements:

- Reproducible: Lua and LuaRocks downloaded with pinned versions and verified checksums.
- Small: runtime image without compilers; multi-stage builds in the generated
  Dockerfile (`hecate docker init`).
- Out-of-the-box TLS: the runtime and build images install the system CA certificates, because the default trust store of `net` is the operating system's ([ADR 0024](../docs/adr/0024-tls-trust-store.md)); a release check fails otherwise.
- Secure: non-root user, Trivy scan in CI, weekly rebuild.
- Labelled: OCI labels including `org.hecate.lua-version`.

Layout: `docker/<image>/Dockerfile.<variant>` (`runtime`, `build`, `dev`) and `docker/bake.hcl` (buildx bake
matrix). Build from the repository root: `docker buildx bake -f docker/bake.hcl runtime-debian`.

Compose stack (OQ-135): `docker/compose/` has `compose.dev.yaml` (the build image, reload and Swagger UI reading the contract through the CORS filter, no proxy) and `compose.prod.yaml` (an application image `FROM hecateframework/runtime`); see the how-tos `run-with-docker-compose` and `render-the-contract-with-docker-compose`.
