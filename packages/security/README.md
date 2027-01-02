# `hecate-security`

> Authentication (bearer tokens, JWT, sessions), authorisation policies, password hashing.

| | |
|---|---|
| Module | `hecate.security` |
| Rock | `hecate-security` |
| Layer | 3 — Framework |
| Roadmap phase | 5 |
| Status | in progress: bearer authentication, authorisation, JWT verification and password hashing; sessions and the OpenAPI emission are not built |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`json`](../json), [`kernel`](../kernel), [`reactor`](../reactor) |
| Used by | — |
| Native code | `luasodium` (libsodium, which must be installed), ADR 0030 |
| Specification | [roadmap.md](../../docs/roadmap.md) |
| Decisions | [ADR 0030](../../docs/adr/0030-luasodium-for-cryptography.md), [ADR 0039](../../docs/adr/0039-security-design.md) (Proposed) |
| Agent | [`pkg-security`](../../.claude/agents/pkg-security.md) |
| Repository | read-only mirror `hecate-framework/hecate-security`, generated from this directory (ADR 0017) |

## Responsibilities

- authenticators as filters
- policies (attribute-based)
- password hashing (Argon2id)
- OpenAPI security schemes emission

## Non-goals

- identity provider

## Standards and references

- RFC 7519 (JWT)
- RFC 6750 (bearer tokens)
- RFC 9106 (Argon2)
- OWASP ASVS

## Public API

- `security.Principal({ subject, scopes?, claims? })`: the identity a request was authenticated as;
  `principal:has_scope(scope)`.
- `security.BearerAuthentication({ verify, realm?, optional? })`: a filter that reads the token of the
  `Authorization` header field (RFC 6750), calls `verify(token, request)` (a `Principal`, or nil to refuse) and sets
  `request.principal`. `optional = true` lets a request without bearer token pass; a refused token never passes.
- `security.Authorisation({ scopes?, policy?, realm? })`: a filter that requires every scope and then asks
  `policy(principal, request)`; only `true` grants.
- `security.JwtVerifier({ algorithm, key, issuer, audience, type?, leeway?, clock? })`: verifies a JSON Web Token
  (RFC 7519, RFC 8725) with one algorithm, `"HS256"` or `"EdDSA"`, and a key of exactly 32 bytes (the shared secret,
  or the Ed25519 public key; a JWK gives it base64url encoded, so decode it first). `verifier:verify(token)` gives a
  `Principal` (`sub`, the space-separated `scope`, the payload as `claims`), or nil to refuse: signature, `iss`, `aud`,
  `exp` and `sub` are required, `nbf` is honoured, `typ` is checked when `type` is given, a `crit` header refuses, and a
  token is at most 8192 bytes. It signs nothing, and reads neither `kid` nor a key set.
- `security.PasswordHashing({ passes?, memory? })`: argon2id (libsodium), run on a pool thread. `hashing:hash(password)`
  (*suspends*) returns the string to store; `hashing:verify(password, stored)` (*suspends*) answers true only for the
  password of the hash, and with `stored = nil` (unknown account) costs one hash and answers false;
  `hashing:needs_rehash(stored)` tells that the cost changed. Defaults: 2 passes over 64 MiB. Passwords of at most
  4096 bytes.

Password hashing needs the libsodium library: `libsodium-dev` (Debian, Ubuntu), `brew install libsodium` (macOS),
`vcpkg install libsodium:x64-windows` (Windows).

```lua
local tokens = security.JwtVerifier({
  algorithm = "HS256", key = secret, issuer = "https://auth.example", audience = "orders",
})
local authentication = security.BearerAuthentication({
  realm = "orders",
  verify = function(token) return tokens:verify(token) end,
})
local writes = security.Authorisation({ realm = "orders", scopes = { "orders.write" } })
local routes = kernel.routes("orders", { filters = { authentication, writes } })
```

## Layout (once implemented)

```text
src/hecate/security/init.lua   public entry point
src/hecate/security/           principal, bearer, authorisation, jwt, password, internal/
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
```
