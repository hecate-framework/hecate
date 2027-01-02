# `hecate-security`

> Authentication (bearer tokens, JWT, sessions), authorisation policies, password hashing.

| | |
|---|---|
| Module | `hecate.security` |
| Rock | `hecate-security` |
| Layer | 3 — Framework |
| Roadmap phase | 5 |
| Status | in progress: bearer authentication, authorisation, JWT verification, sessions, password hashing and the OpenAPI security schemes; user guide and examples written; review remains |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`http`](../http), [`json`](../json), [`kernel`](../kernel), [`log`](../log), [`reactor`](../reactor) |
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
  token is at most 8192 bytes. For OAuth access tokens give `type = "at+jwt"` (RFC 9068). A refusal is logged with its reason (`hecate.security.token_refused`,
  `informational`). It signs nothing, and reads neither `kid` nor a key set.
- `security.Sessions({ store, idle_timeout?, lifetime?, cookie_name?, same_site?, clock?, trusted_origins? })`: server-side sessions.
  `sessions:start(request, principal)` (*suspends*), after the application has authenticated someone, and
  `sessions:finish(request)` (*suspends*) return the `http.SetCookie` to set on the response;
  `sessions:principal(request)` (*suspends*) reads it, and `sessions:check_origin(request)` is the cross-origin check
  below, which `start`, `finish` and the filter make. `start` and `finish` refuse (`403`) an unsafe request of another
  origin, `trusted_origins = { "https://app.example" }` naming the exceptions; mark a login response
  `Cache-Control: no-store`. A `cookie_name` without the `__Host-` prefix lets a sibling subdomain plant a cookie. The cookie (`__Host-session`, `Secure`, `HttpOnly`,
  `SameSite=Lax`) holds a random token only. Idle timeout 30 minutes, lifetime 12 hours.
- `security.SessionAuthentication({ sessions, optional? })`: the filter. It sets `request.principal`,
  answers `401` without a live session (unless `optional`) and `403` to an unsafe request of another origin.
- `security.MemorySessionStore({ max_sessions?, max_sessions_per_subject?, clock? })`: the sessions of one process (at most 10000, and
  10 of one subject, by default; the least recently used goes first). With
  several processes, write a store: `get(id)`, `put(id, record)`, `touch(id, seen_at)` (never re-creates) and
  `delete(id)`.
- `security_scheme()` of both authentication filters (and of `Sessions`): the OpenAPI Security Scheme Objects,
  for the `security_schemes` option of the document.
- `security.PasswordHashing({ passes?, memory? })`: argon2id (libsodium), run on a pool thread. `hashing:hash(password)`
  (*suspends*) returns the string to store; `hashing:verify(password, stored)` (*suspends*) answers true only for the
  password of the hash, and with `stored = nil` (unknown account) costs one hash and answers false;
  `hashing:needs_rehash(stored)` tells that the cost changed. Defaults: 2 passes over 64 MiB. Passwords of at most
  4096 bytes.

Security events are logged through `log.default()` with a `code`, a `reason`, the method, the path and, when known, the
subject, never a credential (a secret that a path carries, as a reset link does, is logged with the path): `hecate.security.authentication_refused` (a refused bearer token: `warning`; a session
cookie without live session: `informational`), `authorisation_refused` and `request_refused` (cross-origin), both
`warning`, and `session_started` (`informational`). A request with no credential is not logged. `PasswordHashing` logs
nothing: the application knows the account.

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
src/hecate/security/           principal, bearer, authorisation, jwt, password, sessions, session_authentication, session_store, internal/
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
```
