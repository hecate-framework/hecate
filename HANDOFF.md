<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Release automation: release.yml, docker.yml, cli-e2e.yml, website.yml and the release tasks (OQ-46 modules, LICENSES-rust in binary rocks, binary rock per platform)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-05T14:10:57Z
- last_update: 2026-12-05T12:40:57Z

## Done

- `release.yml`: job `binary-rocks` (3 platforms, `pack-rock net` and `json`, artifacts `rocks-*`), PR paths extended. Unverified until CI runs.

- Task `pack-rock <package>` (`tools/tasks/pack_rock.lua`, tests with a faked LuaRocks, automation.md, changelog); `build_native.targets`. Not run against a real LuaRocks yet (no native build in this session): check it in the `release.yml` wiring.

- Binary rock, part 1: pure helpers `rockspec.binary_text` and `licence_page_problems` (tests), licence page check in `check-rockspecs`. Lint, typecheck, check-rockspecs ok.

- OQ-46: `build.modules` generated from `src/` and checked (`rockspec.module_name/modules_block/module_problems`, tests, automation.md, changelog).

- `pack-rock`: CI run showed `File not found: tools/../.hecate/.../hecate-net-0.0.0-1.rockspec` (relative root + `cd stage`); now passes the bare rockspec file name. Lint ok; tools tests only fail on pre-existing missing native modules (hello example, tcp_echo bench).

- `pack-rock`: CI run (3 platforms) failed on `Could not satisfy dependency hecate-core` (unpublished rocks); now `--deps-mode none`. Lint/tests below; CI rerun pending.

- `binary-rocks`: CI (3 platforms) showed macOS and Linux passing and Windows failing at link (`/usr/bin/link` of Git's bash shadowed MSVC `link.exe`); the pack step now runs under `pwsh` on every platform. CI rerun pending.

- Merged main twice (CHANGELOG conflicts, both sides kept) and fixed markdownlint MD029 of this file; the conflict had stopped CI from running. CI of 6d629bc all green: ci, docs, website, release (`binary rocks` on ubuntu, macos, windows; build and install jobs of the release rehearsal too).

- Task `release verify` (`tools/tasks/release.lua`, tests, automation.md, changelog). Lint, typecheck, glossary ok; the tools test pool aborts early on pre-existing native-module errors, so run `LUA_PATH="tools/?.lua;tools/lib/?.lua;tools/harness/?.lua;;" lua tools/harness/run_file.lua tools/tests/release_test.lua`.

- Task `release prepare <version>` step 1 (VERSION and changelog promotion, tests, automation.md, changelog).

- Task `release sbom` step 1 (`tools/lib/sbom.lua`, tests, automation.md, changelog). Lint, typecheck, glossary, links ok.
- `release.yml`: job `sbom` (bootstrap toolchain, `release sbom`, artifact `sbom`), paths extended; automation.md, changelog. Lint, check-links ok; CI rerun pending.

- Task `release rocks [--plan]` step 1 (`tools/lib/rock_plan.lua`, publication order, tests, automation.md, changelog). Lint, typecheck, glossary, links ok; CI rerun pending.

- Task `release prepare` step 2: sets the `version` field of each top-level module (`rockspec.set_module_version`, test, automation.md).

- Task `release sign <dir>` step 1 (`SHA256SUMS`, tests, automation.md, changelog). Lint, typecheck ok; CI rerun pending.

- Task `release packages <dir>` step 1 (`tools/lib/package_manifests.lua`: Homebrew formula and winget manifests from `SHA256SUMS`, tests, automation.md, changelog).

- Linux aarch64 archive: `RELEASE_TARGETS`, job `build-linux-glibc-arm` (`ubuntu-24.04-arm`, same script, archive only), draft-release expects 8 files; docs, changelog, test. CI of bb163b0 all green on 3 platforms (the arm glibc build and the 8-file release rehearsal included). Next: arm Alpine/packages (`linux_package` x86_64 only).

- `cli-e2e.yml` verified: covered by `cli_e2e_test` in `ci.yml` on the three platforms (automation.md says so; no separate workflow). `docker.yml` and `website.yml` exist on main.

- Task `release sbom` step 2 (`sbom.parse_cargo_lock`, `parse_vendored`: Rust crates and vendored C libs as `CONTAINS` packages, tests, automation.md, changelog). Lint, typecheck ok.

- `release verify`: compatibility page (new, English) and its check (`release.compatibility_problems`, tests, automation.md, changelog). French page added (2026-12-05).

- Arm Alpine package (owner request of 2026-12-05): `linux_package.asset_name/apk_pkginfo` take the architecture, `package-cli --format=apk --arch=aarch64`, `--list-assets` gives 9 files, job `build-linux-musl-arm` (`ubuntu-24.04-arm`), smoke row `alpine:3.20` on the arm runner, docs, changelog, tests. CI rerun pending.

- Windows arm64 archive (owner request of 2026-12-05): `RELEASE_TARGETS`, matrix `windows-11-arm` in `build`, `msvc-env` arm64 variant, winget arm64 installer, 10 files; docs, changelog, tests. First run of that runner: watch CI (bootstrap, Rust, MSVC arm64 are untested).

- Signing (OQ-154, owner keys of 2026-12-05, public keys in `keys/`): `linux_package.apk_streams/apk_sign`, task `release sign-packages` (apk RSA-SHA256 stream, `rpmsign`, Arch `.sig`; tests), job `sign` (environment `release` on a tag, throwaway keys in a rehearsal), smoke jobs install the signed packages and verify, draft job attaches `keys/`, the SBOM and `SHA256SUMS` (+ attestation of both); `list-assets` has 24 names. GitHub attestations (Sigstore, no new action) replace cosign: no new third-party dependency. First CI run of this: watch it (`environment: ''` on a pull request, rpmsign, apk verification with the throwaway key).

- OQ-156 workflows: `release-prepare.yml`, `release-tag.yml`, label `release`, automation.md, changelog. Not runnable before it is on `main` (a `workflow_dispatch` workflow is listed only from the default branch): the first real run is the owner's; the App needs Contents and Pull requests (write) on `hecate`, which the owner granted.

- Task `release notes [--out=<file>]` (`release_notes`: changelog section grouped by kind then package scope; the draft job appends it to the release notes; tests, automation.md, changelog). Lint, typecheck, links ok; CI rerun pending (check the `draft release` job only runs on a tag: `lua tools/run.lua release notes` was not run in the workflow).

## Next steps

Owner decision of 2026-12-05 (on this pull request): signing and publishing are part of this item now, not owner gates to wait for. The owner created the keys and set the secrets of environment `release` (names in `docs/architecture/automation.md` once written: `RELEASE_APK_SIGNING_KEY`, `RELEASE_APK_KEY_NAME`, `RELEASE_GPG_PRIVATE_KEY`, `RELEASE_GPG_PASSPHRASE`, `RELEASE_GPG_KEY_ID`, `RELEASE_LUAROCKS_API_KEY`, Docker Hub username and token; winget postponed; public keys supplied by the owner). Jobs that use them run in environment `release`.

1. Post-publish workflow (`release: published`): `release rocks` step 2 (publish in the planned order, sources from the mirrors once `split.yml` has pushed the tags), tap push, Docker images. Binary rocks attached to the draft.
2. arm64 `.deb` and `.rpm` (OQ-156 is resolved and its workflows are done).
3. Tick the item only when all parts are done.

## Doubts and questions for the owner (run of 2026-12-03)

- Everything left in "Next steps" is publication or signing (rocks step 2, cosign, tap, winget) and is an owner gate; the run found nothing it may build without a decision. Please say whether this pull request may be reviewed as it is (item part delivered) or which remaining step to build next.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
