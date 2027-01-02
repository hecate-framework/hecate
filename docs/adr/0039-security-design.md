# 0039 — Design of the `security` package

- **Status:** Proposed
- **Date:** 2027-01-02
- **Deciders:** project owner
- **Packages:** security
- **Related:** [ADR 0018](0018-error-signalling.md), [ADR 0025](0025-ambient-context.md), [ADR 0030](0030-luasodium-for-cryptography.md), OQ-209

## Context

The `security` item of Phase 5 has a scope (authentication with bearer tokens, JWT and sessions, authorisation policies,
password hashing) and an accepted cryptography dependency (ADR 0030), but no specification of its public behaviour.
Standards: RFC 6750 (bearer tokens), RFC 7519 (JWT), RFC 8725 (JWT best current practices), RFC 9106 (Argon2).

## Options considered

1. **Filters over a verification function.** The package reads the credential and answers the protocol errors; the
   application (or a verifier shipped by the package) turns a credential into a principal. Works with opaque tokens, JWT
   and test doubles alike. Consequence: the application writes a few lines to choose the verifier.
2. **A JWT-centred component** configured by keys. Shorter for JWT, but opaque tokens and sessions need a second
   mechanism, and the choice of algorithm spreads into the filter.

## Decision

Option 1.

- **Principal.** `security.Principal` is the identity a request was authenticated as: a `subject` (non-empty string), a
  list of `scopes` and a table of `claims`. An authentication filter stores it in `request.principal`.
- **Bearer tokens.** `security.BearerAuthentication` is a `kernel` filter. It reads the token from the `Authorization`
  header field only (RFC 6750 section 2.1); the form and query methods of sections 2.2 and 2.3 are not offered (a token
  in a URI ends in logs). It answers as section 3: no credential, `401` with a challenge without `error`; a malformed or
  repeated `Authorization` field, `400` `invalid_request`; a refused token, `401` `invalid_token`. Authentication is
  required unless `optional = true`; a refused token is refused either way.
- **Verifier.** `verify(token, request)` returns a `Principal`, or nil to refuse. Anything else, or a raised error, is a
  server error: the filter never lets a request pass on a doubtful answer.
- **Authorisation.** A policy is a function `(principal, request) -> boolean` (attribute-based: it reads the principal
  and the request). Only the value `true` grants. `security.Authorisation` is a filter that applies one policy: `401`
  without a principal, `403` when the policy refuses, with `insufficient_scope` (section 3.1) when a required scope is missing. The filter takes a list of required `scopes`, a `policy`, or both.
- **No value of a credential** appears in a response, an error message or a log (OQ-111).
- **Password hashing** is argon2id through `luasodium`, in the string format of libsodium, run outside the reactor
  thread (the package depends on `reactor` for the offload).
- **JWT.** `security.JwtVerifier` verifies and does not sign. It takes one algorithm (`HS256` or `EdDSA`) and one key
  from its configuration, never from the token header, and `none` does not exist (RFC 8725 sections 3.1 and 3.2). It
  requires `iss`, `aud`, `exp` and `sub`, so that a token of another issuer or audience, or one that never expires, is
  refused; `issuer` and `audience` have no default. A refused token is nil (ADR 0018), as `verify` of the filter expects.
- **Sessions** are held by the server: the cookie carries a random token of 256 bits and nothing else, so that a
  session can be ended at once and no data is on the client. The rejected alternative, a signed cookie holding the
  principal, needs no store and cannot be revoked before it expires. `security.Sessions` works over a store of four
  methods (`get`, `put`, `touch`, `delete`) under the SHA-256 of the token; `MemorySessionStore` is the one shipped. The
  cookie is `__Host-session`, `Secure`, `HttpOnly`, `SameSite=Lax`, without `Max-Age`; there is no option to drop
  `Secure`. A session ends after 30 minutes without use or 12 hours in all (OWASP ASVS), and `start` ends the session
  the request came with. The store holds copies of the scopes and claims. `MemorySessionStore` holds at most 10 sessions
  of one subject and drops the least recently used, so that one account cannot push the others out.
- **Cross-site requests.** `security.SessionAuthentication`, and `start` and `finish` of the sessions (login and logout
  forgery), answer `403` to a method other than `GET`, `HEAD` and
  `OPTIONS` from another origin: `Sec-Fetch-Site` other than `same-origin` or `none`, else an `Origin` that is not
  `https://` and `Host` (plain HTTP on a loopback host only); an origin of `trusted_origins` passes, as does a request with neither field (not a browser). No
  anti-forgery token is issued. Without a live session it answers `401` with the challenge `Cookie` (no scheme is
  registered for cookies); `Authorisation` then refuses without a Bearer challenge.
- **Logging** (OWASP ASVS V16). Refusals and the start of a session are records of `log.default()` with a code, a
  reason, the method, the path and the subject when known; a request without any credential is not logged. A secret
  carried in a path is logged with it. The subject
  may be personal data: an application that must not log it gives principals an opaque one.
- **OpenAPI.** `openapi.build`, and the `openapi` option of the application, take `security_schemes` (Security Scheme
  Objects by name), which `BearerAuthentication:security_scheme()` and `Sessions:security_scheme()` provide; a route
  names them in its `security` field, and a name that is not declared is refused. The field installs no filter and no
  filter fills it: linking them would have the contract depend on how filters are nested.

## Consequences

- Password hashing uses the interactive cost of libsodium by default (2 passes, 64 MiB); a password is at most 4096
  bytes; `verify` without a stored hash costs one hash, so that the time of a refusal does not name existing accounts.
- The function run on the pool requires `luasodium` from `LUA_PATH`; when only `package.path` has it (`hecate test`),
  it takes the search paths of the caller.
- The verification asked by ADR 0030 passed on Linux, macOS and Windows (2027-01-02, Lua 5.5.1, `luasodium` 2.4.1;
  Windows with libsodium of vcpkg). CI installs both with `.github/actions/libsodium`. How libsodium is provided in
  Docker images and binary rocks is still to be decided.
- `security` depends on `core`, `http`, `json`, `kernel` and `reactor`. Bearer authentication and policies
  need no native library.
- The route field `security` stays a declaration of the contract: an application keeps it and its filters in step.
- libsodium has no RSA or ECDSA: which JWT algorithms exist is OQ-209. `luasodium` gives HMAC-SHA-256 for a key of
  32 bytes only, so a longer `HS256` secret is refused (no HMAC of our own, ADR 0030).
- Key rotation (`kid`, JWK sets) is not built: one verifier has one key.
- `MemorySessionStore` is per process: an application of several processes gives its own store. Ending every session
  of one subject is not built.
- A route takes one authentication filter: each one resets `request.principal`.
- The principal is not bound in the ambient context yet (ADR 0025 names it as a candidate).

## Verification

Unit tests of the challenges against RFC 6750, of fail-closed behaviour and of the absence of the token in messages;
security review before the item is ticked.
