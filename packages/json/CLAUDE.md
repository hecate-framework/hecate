# Agent context — `hecate.json`

You are working inside `packages/json`. Read the root `CLAUDE.md` first; this file adds
package-specific context. Specialist agent: `pkg-json`.

## Purpose

Fast, correct JSON codec (RFC 8259) with integer/float fidelity, explicit null and array markers, and precise error positions.

## Read before changing anything

- Specification: `docs/architecture/schemas-and-contracts.md`
- Decisions: ADR 0020 (yyjson decoder, native encoder), ADR 0021 (Rust as a build-time tool); owner decisions OQ-48, OQ-49, OQ-51 in `docs/open-questions.md`
- Glossary: `docs/glossary.md` · Coding standards: `docs/architecture/coding-standards.md`
- This package's `README.md` (scope, dependencies, status)

## Boundaries

- Allowed dependencies: `hecate.core`.
  Anything else requires an ADR; `check-boundaries` fails otherwise.
- Native code: C decoder over vendored yyjson (`csrc/`), Rust encoder (`native/`); both native modules are required at run time (no fallback backend, OQ-53); expected results live in fixtures under `tests/fixtures/`.
- Out of scope: schema validation (see `schema`).
- If your task needs a change in another package, stop and describe the needed change
  instead of making it (unless the task explicitly spans packages).

## Invariants (must hold after every change)

- round-trip stability for every value it can encode
- never produces invalid UTF-8
- depth and size limits configurable, with safe defaults
- a table whose metatable has a function `__pairs` is encoded through it (OQ-94), a table without one is read raw; the closing value of `__pairs` is ignored; the entries collected by all the `__pairs` iterations of one encoding share a budget of about `max_size / 2`, and an endless iteration ends with `size_limit`; an iterator that yields a string key or an integer key twice is refused with `duplicate_key` (path of the object or array, key not echoed; string keys are tracked by hash and verified on a match, never copied); a value raised by `__pairs` or its iterator is raised again by `encode` as the very same value (no `EncodeError`, no traceback)

## Test strategy

- JSONTestSuite conformance
- fixture-based decode and encode tests, oracle-free fuzzing (never crashes, valid UTF-8, round-trip), JSONTestSuite corpus (`lua tools/run.lua fetch-fixtures json`)
- property tests: decode(encode(x)) == x

Plus, for every change: unit tests for public behaviour, LuaLS annotations on public API
(`---@async` on anything that may suspend), README "Public API" section updated.

## Known pitfalls

- the native encoder is built on `mlua` and must be loaded on a thread that stays alive (`internal/backend.lua`, `on_a_kept_thread`): loaded on first use inside a coroutine that is then collected, the next error returned by the encoder crashes the process (OQ-162, OQ-163). Never `require` `hecate.json.encoder_native` from application code, and never remove the kept thread
- empty table: object or array?
- NaN/Infinity are not JSON
- large integers beyond 2^53 in other languages

## Standards

- RFC 8259
- RFC 6901 (JSON Pointer)
- I-JSON, RFC 7493
