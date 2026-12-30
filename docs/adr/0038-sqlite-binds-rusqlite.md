# 0038 — The SQLite driver binds `rusqlite`

- **Status:** Proposed (the choice of the library is the owner's, 2026-12-30; the ADR waits for acceptance)
- **Date:** 2026-12-30
- **Deciders:** project owner
- **Packages:** sqlite
- **Related:** [ADR 0037](0037-database-drivers-bind-rust-libraries.md) (lists `sqlite` as "later" and decides nothing for it),
  [ADR 0014](0014-wire-protocol-drivers-in-lua.md), [ADR 0021](0021-rust-native-modules.md), OQ-182

## Context

The first version of `hecate.sqlite` was a C binding of the SQLite amalgamation, vendored in the repository (about 420 lines
of C of ours and a 9.8 MB source file), called synchronously. Execution on the libuv thread pool was not possible with
`reactor.offload`, which copies arguments and results as one string and cannot carry a connection handle (OQ-182, point 3).
After ADR 0037 the other two SQL drivers bind Rust libraries, in a crate of their own, and wake the reactor through a
loopback socket.

Measured on 2026-12-30 (one machine, in memory, 50 000 rows; details in OQ-182): our C binding built tuples at 1 680 000
narrow rows/s; a throwaway `rusqlite` binding at about 800 000 and `sqlx`'s SQLite feature at 301 000 (called in process);
`lsqlite3complete` at 820 000 with tuples built in Lua. A worker thread owning a `rusqlite` connection, woken through a
socket, kept the reactor free during a long query and read 825 000 narrow rows/s, but a point query costs about 20 000 per
second instead of 470 000 in process (about 12 000 through the finished driver and `hecate.sql`).

## Options considered

1. **Keep the C binding and the vendored amalgamation.** Fastest; C of ours (memory safety by hand) and a vendored source;
   the offload still needs a design in `hecate.reactor`.
2. **The existing Lua binding `lsqlite3complete`.** No C of ours; a third-party rock bundling an older SQLite, with build
   options we do not choose; does not solve the offload.
3. **`rusqlite` with its `bundled` feature**, on a worker thread of ours. No `unsafe` of ours, nothing vendored, the same
   pattern as the other two drivers; large results about half as fast as the C binding, small calls slower because of the
   thread hop.
4. **`sqlx` with its SQLite feature.** One library family; three times slower than `rusqlite` here.

## Decision

Option 3 (owner, 2026-12-30). `hecate-sqlite` has a native crate `packages/sqlite/native` that depends on `mlua` and
`rusqlite` (feature `bundled`, no `load_extension`); no `unsafe`; the versions are pinned by `Cargo.lock`. One worker thread
per connection owns the SQLite connection; the Lua layer is woken by one byte on a loopback connection accepted with
`hecate.net`, as in `hecate.mysql`. A call that is cancelled or expires interrupts the statement (`sqlite3_interrupt`).
`hecate.sqlite` therefore depends on `hecate.net`.

## Consequences

- The C file and the vendored amalgamation are removed; the SQLite version is the one of `libsqlite3-sys`, updated with the
  crate (OQ-182 point 4 is answered that way).
- A Rust toolchain, or prebuilt modules, for SQLite users, as for PostgreSQL and MySQL; `rusqlite`, `libsqlite3-sys` and their
  dependencies are new third-party crates, approved by this ADR when it is accepted.
- A point query is twenty to forty times slower than in process; this is the price of not blocking the reactor, and applies to
  every offload design.

## Verification

The conformance suite of `hecate.sql` against the real module on the three platforms, the leak test, `cargo` audit and
`cargo deny` of the crate, the benchmark `sqlite/bulk`.
