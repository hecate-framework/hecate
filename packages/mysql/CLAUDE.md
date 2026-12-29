# Agent context — `hecate.mysql`

You are working inside `packages/mysql`. Read the root `CLAUDE.md` first; this file adds
package-specific context. Specialist agent: `pkg-mysql`.

## Purpose

MySQL and MariaDB driver: hecate.sql over the Rust library sqlx.

## Read before changing anything

- Specification: `docs/architecture/data-access.md`
- Decisions: `docs/adr/0037-database-drivers-bind-rust-libraries.md`
- Glossary: `docs/glossary.md` · Coding standards: `docs/architecture/coding-standards.md`
- This package's `README.md` (scope, dependencies, status)

## Boundaries

- Allowed dependencies: `hecate.core`, `hecate.reactor`, `hecate.net`, `hecate.sql`.
  Anything else requires an ADR; `check-boundaries` fails otherwise.
- Native code: `native/` (Rust, no `unsafe`); the protocol, login and TLS belong to the library, not to this package.
- The contract between the module and the Lua layer: `native/README.md`.
- Out of scope: X Protocol.
- If your task needs a change in another package, stop and describe the needed change
  instead of making it (unless the task explicitly spans packages).

## Invariants (must hold after every change)

- implements `sql` interfaces and passes the conformance suite

## Test strategy

- integration against MySQL and MariaDB, two versions each

Plus, for every change: unit tests for public behaviour, LuaLS annotations on public API
(`---@async` on anything that may suspend), README "Public API" section updated.

## Known pitfalls

- the defaults of the library change how statements are read (`IGNORE_SPACE`, `PIPES_AS_CONCAT`)
- zero dates
- `reset()` cannot send `COM_RESET_CONNECTION`

## Standards

- MySQL client/server protocol
- MariaDB protocol extensions
