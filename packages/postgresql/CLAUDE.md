# Agent context — `hecate.postgresql`

You are working inside `packages/postgresql`. Read the root `CLAUDE.md` first; this file adds
package-specific context. Specialist agent: `pkg-postgresql`.

## Purpose

PostgreSQL driver: `hecate.sql` over the Rust library `tokio-postgres` (ADR 0037).

## Read before changing anything

- Specification: `docs/architecture/data-access.md`
- Decisions: `docs/adr/0037-database-drivers-bind-rust-libraries.md`
- The contract between the Rust module and the Lua layer: `native/README.md`
- Glossary: `docs/glossary.md` · Coding standards: `docs/architecture/coding-standards.md`
- This package's `README.md` (scope, dependencies, status)

## Boundaries

- Allowed dependencies: `hecate.core`, `hecate.reactor`, `hecate.net`, `hecate.sql`, `hecate.log`.
  Anything else requires an ADR; `check-boundaries` fails otherwise.
- Native code: `native/` (Rust, no `unsafe`); the protocol, login and TLS belong to the library, not to this package.
- Out of scope: logical replication (later).
- If your task needs a change in another package, stop and describe the needed change
  instead of making it (unless the task explicitly spans packages).

## Invariants (must hold after every change)

- implements `sql` interfaces and passes the conformance suite
- errors and logs never hold a parameter value, row data or the password (OQ-111): DETAIL, CONTEXT and the internal query of a server error are dropped
- a server or argument error leaves the session usable; a transport failure, a protocol violation or a cancelled wait closes it
- write as little as possible: what the library does is not done again here

## Test strategy

- integration against the two latest major versions

Plus, for every change: unit tests for public behaviour, LuaLS annotations on public API
(`---@async` on anything that may suspend), README "Public API" section updated.

## Known pitfalls

- `DISCARD ALL` and the statement cache of the module
- pipelining errors
- the wake-up bytes of the two loopback streams

## Standards

- PostgreSQL protocol v3 (implemented by the library)
