# Agent context — `hecate.postgresql`

You are working inside `packages/postgresql`. Read the root `CLAUDE.md` first; this file adds
package-specific context. Specialist agent: `pkg-postgresql`.

## Purpose

PostgreSQL driver implementing the frontend/backend protocol v3 in Lua.

## Read before changing anything

- Specification: `docs/architecture/data-access.md`
- Decisions: `docs/adr/0014-wire-protocol-drivers-in-lua.md`
- Glossary: `docs/glossary.md` · Coding standards: `docs/architecture/coding-standards.md`
- This package's `README.md` (scope, dependencies, status)

## Boundaries

- Allowed dependencies: `hecate.core`, `hecate.reactor`, `hecate.net`, `hecate.sql`.
  Anything else requires an ADR; `check-boundaries` fails otherwise.
- Native code: none. Cryptography comes from `luasodium` (ADR 0030), a third-party rock allowed by that ADR, behind `hecate.postgresql.crypto`.
- Out of scope: logical replication (later).
- If your task needs a change in another package, stop and describe the needed change
  instead of making it (unless the task explicitly spans packages).

## Invariants (must hold after every change)

- implements `sql` interfaces and passes the conformance suite
- errors and logs never hold a parameter value, row data or the password (OQ-111): DETAIL, CONTEXT and the internal query of a server error are dropped
- after a server error the exchange is drained to `ReadyForQuery`; any other failure closes the connection
- the password is only sent to the server in a form the channel protects (SCRAM, or cleartext over TLS)

## Test strategy

- integration against the two latest major versions

Plus, for every change: unit tests for public behaviour, LuaLS annotations on public API
(`---@async` on anything that may suspend), README "Public API" section updated.

## Known pitfalls

- `ParameterStatus` and session state
- pipelining errors

## Standards

- PostgreSQL protocol v3
- RFC 5802/7677 (SCRAM-SHA-256)
