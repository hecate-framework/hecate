# `hecate-security`

> Authentication (bearer tokens, JWT, sessions), authorisation policies, password hashing.

| | |
|---|---|
| Module | `hecate.security` |
| Rock | `hecate-security` |
| Layer | 3 — Framework |
| Roadmap phase | 5 |
| Status | in progress: bearer authentication and authorisation; password hashing, JWT, sessions and the OpenAPI emission are not built |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`kernel`](../kernel) |
| Used by | — |
| Native code | none yet (`luasodium` for the cryptography to come, ADR 0030) |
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

```lua
local authentication = security.BearerAuthentication({ realm = "orders", verify = verify_token })
local writes = security.Authorisation({ realm = "orders", scopes = { "orders.write" } })
local routes = kernel.routes("orders", { filters = { authentication, writes } })
```

## Layout (once implemented)

```text
src/hecate/security/init.lua   public entry point
src/hecate/security/           principal, bearer, authorisation, internal/challenge
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
```
