# Handoff

- roadmap_item: `security`: authentication (bearer tokens, JWT, sessions), authorisation policies, password hashing. Also a ready-made test in `net` that an address is internal.
- status: in-progress
- lock_until: 2027-01-02T11:39:42Z
- last_update: 2027-01-02T10:09:42Z

## Done

- Design: [ADR 0039](docs/adr/0039-security-design.md) (Proposed).

## Next steps

1. `Principal`, `BearerAuthentication`, policies and `Authorisation` (tests first), pure Lua.
2. Password hashing (argon2id, `luasodium`, ADR 0030): libsodium on the three CI platforms.
3. JWT verifier (waits on OQ-209 for asymmetric algorithms; HS256 and EdDSA can be built).
4. Sessions.
5. OpenAPI `securitySchemes` emission and the link with the route field `security`.
6. `net`: test that an address is internal (OQ-206), to give to `check_address`.
7. Docs (guide, how-to, reference), package README, security review.

## Decisions taken (and where they are recorded)

- ADR 0039 (Proposed).
- The roadmap item before this one (distribution channels) is skipped: what is left of it needs accounts, certificates
  or hosting of the owner (Homebrew is delivered, winget postponed).

## Doubts and questions for the owner

- One command of this run was denied by the permission rules: a combined read command that included
  `gh release list -L 5` (rule `Bash(gh release:*)`). It was not retried; release data was not needed.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
