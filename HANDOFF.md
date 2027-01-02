# Handoff

- roadmap_item: `security`: authentication (bearer tokens, JWT, sessions), authorisation policies, password hashing. Also a ready-made test in `net` that an address is internal.
- status: in-progress
- lock_until: 2027-01-02T18:14:15Z
- last_update: 2027-01-02T16:44:15Z

## Done

- Design: [ADR 0039](docs/adr/0039-security-design.md) (Proposed).
- `Principal`, `BearerAuthentication`, `Authorisation` with unit tests, package README, changelog (`feat(security)`).
- `net.is_internal_address` (OQ-206), tests and README (`feat(net)`).
- ADR 0030 verification on Linux, macOS and Windows (throwaway workflow, removed): passed.
- `PasswordHashing` (argon2id on the pool), tests, README, changelog, CI action `.github/actions/libsodium`.
- CI of the password hashing green on Linux, macOS and Windows (`41212af`).
- `JwtVerifier` (`HS256` with 32-byte secrets, `EdDSA`), tests, README, changelog, ADR 0039, OQ-209 and #400 (`6ca1222`).
- `Sessions`, `SessionAuthentication`, `MemorySessionStore`, tests, README, changelog, ADR 0039.
- `security_schemes` of the OpenAPI document (`openapi`, `kernel`) and `security_scheme()` on the authentications.
- Security review of `JwtVerifier` and the sessions: no critical or high finding; the two medium and three low ones
  fixed with tests.
- Log records of refused authentications and authorisations, cross-origin refusals and session starts.
- Security review of `Principal`/filters and `is_internal_address`: a hole in `scopes` dropped required scopes (fixed, with test), the Azure platform
  address added. The review of the whole package is still due before the item is ticked.

## Next steps

1. Docs (guide, how-to, generated reference, French), tested example, API and security review of the whole package before the item is ticked.

## Decisions taken (and where they are recorded)

- ADR 0039 (Proposed).
- The roadmap item before this one (distribution channels) is skipped: what is left of it needs accounts, certificates
  or hosting of the owner (Homebrew is delivered, winget postponed).

## Doubts and questions for the owner

- `tools/cloud/setup.sh` now installs libsodium and `luasodium`: paste it again into the cloud environment.
- How libsodium is provided in the Docker images and binary rocks is not decided (ADR 0030, ADR 0039).
- One command of this run was denied by the permission rules: a combined read command that included
  `gh release list -L 5` (rule `Bash(gh release:*)`). It was not retried; release data was not needed.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
export LUA_PATH="$(luarocks path --lr-path)" LUA_CPATH="$(luarocks path --lr-cpath)"  # luv, before the tests
lua tools/run.lua build-native json  # and http, net: before the security tests
luarocks --tree .hecate/rocks install luasodium 2.4.1-2  # after apt-get install libsodium-dev
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
