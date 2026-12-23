# Versioning and distribution

Status: implemented for the release candidates `0.1.0rc1` to `0.1.0rc8` (tags `0.1.0rc1-0` to `0.1.0rc8-0`); `0.1.0` is
prepared (state of 2026-12-15). Docker Hub is the only registry, winget is postponed, and there are no installer scripts.
[ADR 0005](../adr/0005-single-brand-monorepo-lockstep-versioning.md)
(Accepted), [ADR 0010](../adr/0010-self-contained-cli-and-managed-toolchains.md) (Accepted).

## Versions

- Semantic Versioning 2.0.0, **lockstep** for all packages (`VERSION` file at the root).
- `0.x`: minor versions may break APIs; each break is listed in the changelog with a
  migration note. From `1.0`, breaking changes only in major versions.
- A pre-release is `X.Y.Z` followed by `alpha`, `beta`, `rc` or `pre` and a number (`0.1.0rc8`). `VERSION` holds the version
  without the revision (`0.1.0`).
- A release tag, a GitHub release and a rock are named `<version>-<revision>` in LuaRocks form, without a `v` (`0.1.0rc8-0`).
  The revision is `0` for the first build of a version; it is raised for a packaging fix. The grammar and the steps are
  in [cli-and-packaging.md](cli-and-packaging.md#releases) and [automation.md](automation.md).
- Development rockspecs: `scm-1`; the rockspec of a release is written from it at the tag (`release publish-rocks`).
- A release is prepared by `release-prepare.yml` (a pull request that sets `VERSION` and the changelog section), tagged by
  `release-tag.yml` when that pull request is merged, built into a draft by `release.yml`, and published by the owner;
  `publish.yml` and `docker.yml` then publish the rocks, the Homebrew formula and the Docker images.

## Making the Lua version obvious

A user must know at a glance which Lua version a Hecate installation uses:

| Place | Shows |
|---|---|
| `hecate version` | Hecate, Lua, LuaRocks, libuv versions and platform |
| `hecate doctor` | the same plus compatibility warnings |
| Every rockspec | `lua >= 5.5, < 5.6` |
| README badge and website header | supported Lua line |
| Release notes | the changelog section of the version, whose heading states the Lua line |
| Changelog headings | `## [0.1.0] — 2026-12-15 — Lua 5.5` |
| Docker tags | `hecateframework/runtime:0.1.0-lua5.5-debian` |
| Website | compatibility matrix page |

### Compatibility matrix (maintained in `website/user/en/reference/compatibility.md`)

| Hecate | Lua | Platforms | Status |
|---|---|---|---|
| 0.x | 5.5 | Linux (x86_64, aarch64), macOS (Apple silicon), Windows (x86_64, aarch64) | release candidates; `0.1.0` prepared |

When 5.4 support arrives (Phase 6), the same Hecate version may support several Lua
lines; the matrix and `hecate doctor` state it explicitly. Artefact naming for 5.4 is
OQ-7.

## Repositories

Decided in [ADR 0017](../adr/0017-monorepo-with-read-only-mirrors.md). GitHub
organisation: [`hecate-framework`](https://github.com/hecate-framework). Website:
<https://hecate.theandre.dev> (provisional domain).

| Repository | Role | Writable |
|---|---|---|
| `hecate-framework/hecate` | monorepo: all development, issues, pull requests, CI, website, Docker, tools | yes |
| `hecate-framework/hecate-<name>` (one per package, e.g. `hecate-router`) | read-only mirror of `packages/<name>` with its own history and the same tags | no (split only) |
| `hecate-framework/homebrew-hecate` | Homebrew tap (formula for the CLI) | release pipeline only |

Mirror contents: the package directory at the mirror root (`README.md`, rockspecs,
`src/`, `csrc/`, `tests/`, `examples/`), plus files injected from
[`.github/mirror-template/`](../../.github/mirror-template/) (read-only notice,
pull-request auto-close workflow). `CLAUDE.md` files are kept in mirrors: they help any
agent reading the package. The package `actions` (mirror `hecate-framework/hecate-actions`) is not a rock: its mirror
holds `setup/action.yml` and the other actions at their paths, so that `uses: hecate-framework/hecate-actions/setup@<ref>`
resolves; it has no rockspec.

Rockspec sources:

```lua
-- released rockspec (written from the scm-1 rockspec by `release publish-rocks`)
source = {
  url = "git+https://github.com/hecate-framework/hecate-router.git",
  tag = "0.1.0-0",
}
-- scm-1 rockspec
source = { url = "git+https://github.com/hecate-framework/hecate-router.git", branch = "main" }
```

The meta-rock `hecate` contains only re-exports and has no mirror: it takes its sources from the monorepo
tag. The data rock `hecate-unicode-data` is versioned by Unicode version, not by the Hecate version (ADR 0032; tag
`v<Unicode version>`).

## Distribution channels

| Channel | Artefact |
|---|---|
| luarocks.org | one rock per package that is a rock (`hecate-<name>`), the meta-rock `hecate`, `hecate-cli`; the packages with native modules (`net`, `json`, `doc`, `http`) also have binary rocks (OQ-41), published by `publish.yml` for Linux (x86_64, aarch64, glibc and musl), macOS and Windows x86_64 (Windows on ARM64 waits for LuaRocks, OQ-167); `hecate-unicode-data` is versioned by Unicode version |
| GitHub Releases | the `hecate` executable for Linux and Windows (x86_64, aarch64) and macOS (aarch64): archives, `.deb`, `.rpm`, Arch and Alpine packages, `.sha256` files and `SHA256SUMS`, an SBOM, build provenance attestations, signed Linux packages (public keys in `keys/`); each release is a draft that the owner publishes, and is immutable afterwards |
| Homebrew | the formula of the tap `hecate-framework/homebrew-hecate`, written by `publish.yml` (macOS on Apple silicon and Linux) |
| Docker Hub | the images below (no GHCR) |
| winget | postponed (owner, 2026-12-05); the manifests are written by `release packages` |
| Installer scripts | not provided (`install.sh`, `install.ps1` were an early idea; the archives and the packages are the supported installation, see the guide page "Install hecate" of the user site) |

Scoop and Chocolatey are not channels (owner, 2026-11-25, [ADR 0010](../adr/0010-self-contained-cli-and-managed-toolchains.md)).

## Docker images

The images are on Docker Hub in the namespace `hecateframework` (the account `hecate` was already taken; owner, 2026-12-05); `RELEASE_DOCKERHUB_USERNAME` of the environment `release` is that namespace.

| Image | Content |
|---|---|
| `hecateframework/runtime` | the `hecate` executable (it embeds Lua 5.5, LuaRocks and libuv, ADR 0029) and the CA certificates; for running applications |
| `hecateframework/build` | runtime + a C toolchain (compilers, CMake, git); for installing the rocks of a project that compile and for building images (multi-stage) |
| `hecateframework/dev` | build + development tools (LuaLS, debugging tools; a formatter once one supports Lua 5.5, OQ-3); for dev containers |

Variants: `debian` (slim) and `alpine`, for `runtime` and `build`. Architectures: amd64 and arm64, each built on a native
runner. Every base image is pinned by digest. No image contains a rock: the framework is a dependency of
the application, installed by `hecate install` from its lockfile (the images only carry the executable of the release,
which the Dockerfiles download and verify against the checksum of the release), and the images are built, smoke-tested,
scanned (Trivy) and pushed by `docker.yml` when a release is published.
Tag: `<hecate-version>-lua<lua-line>-<variant>` (`0.1.0-lua5.5-debian`), a manifest of the two architectures. The moving tags
(`<major.minor>`, `latest`) and a weekly rebuild for the security updates of the base images are specified but **not
implemented**; pull requests only run the static rules (`check-docker`).

## Supply chain

The measures of the pipeline are listed in [automation.md](automation.md#2-workflows-githubworkflows). For a release:

- Every archive and every binary rock has a build provenance attestation (`gh attestation verify`); the assets have
  `.sha256` files and a `SHA256SUMS` file, and an SBOM (SPDX 2.3) is attached. The Linux packages are signed (`.rpm`,
  `.apk`, Arch; the `.deb` is not). The checksums and the SBOM are not signed with Sigstore/cosign (not done).
- The Dockerfiles verify the executable they download against its checksum, and base images are pinned by digest.
- The lockfile of a project holds checksums, and `hecate install` verifies them.
- Reproducible builds are a goal: the archives are deterministic (sorted entries, fixed time and owner).
