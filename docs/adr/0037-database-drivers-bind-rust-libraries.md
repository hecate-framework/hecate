# 0037 — Database drivers bind established Rust libraries

- **Status:** Accepted
- **Date:** 2026-12-28 (accepted by the owner the same day)
- **Deciders:** project owner
- **Packages:** postgresql, mysql, sql, later sqlite, sqlserver
- **Related:** supersedes [ADR 0014](0014-wire-protocol-drivers-in-lua.md) for PostgreSQL, MySQL and MariaDB;
  [ADR 0003](0003-transparent-structured-concurrency.md), [ADR 0021](0021-rust-native-modules.md),
  [spike OQ-193](../spikes/OQ-193.md), OQ-193

## Context

[ADR 0014](0014-wire-protocol-drivers-in-lua.md) has the drivers implement the wire protocols in Lua, on condition that
performance is acceptable. The owner stated on 2026-12-28 that for the SQL drivers the least code to maintain matters most
("reuse a lot of the work that's already been put in by other developers"), that performance is critical, and that each database
keeps a package of its own even if code is duplicated between them, so that one can change library alone.

Measured (one machine, indicative; [spike](../spikes/OQ-193.md)): against the Lua drivers, a binding of a Rust library is about
2 to 2.5 times faster on PostgreSQL and 2.4 to 7 times faster on MySQL for large results, about the same on rows of long text
for PostgreSQL, and about 1.5 times faster on point queries. `tokio-postgres` and `sqlx` run at the same speed on PostgreSQL.

| | `tokio-postgres` 0.7 | `sqlx` 0.9 |
|---|---|---|
| Databases | PostgreSQL | PostgreSQL, MySQL, MariaDB, SQLite |
| SCRAM channel binding | yes | no |
| Cancellation of a running statement | yes (`cancel_token`) | not found |
| `COPY`, `LISTEN` | yes | yes |
| Prepared statement cache | none (the caller keeps statements) | yes, by number (default 100), not by size |
| Reads `PG*` variables or `.pgpass` by itself | no | yes (OQ-181 decided that the driver does not) |

MariaDB's `ed25519` login was not found in `sqlx`. No library here covers SQL Server (to be chosen then).

## Options considered

1. **Keep the Lua drivers.** No new dependency, I/O stays in `hecate.net`. The protocol, login and security fixes of every
   database are written and maintained here.
2. **A specialised library per database**: `tokio-postgres` for PostgreSQL, `sqlx` (MySQL only) for MySQL and MariaDB. Each
   package has its own Rust crate. The best features measured for PostgreSQL; two library interfaces to follow.
3. **`sqlx` everywhere.** One library interface; PostgreSQL loses channel binding and cancellation, and reads the environment.
4. **libpq and the MariaDB C connector.** Official or long-established; C bindings (memory safety by hand), system libraries on
   three platforms.

## Decision

Option 2.

- `hecate-postgresql` binds `tokio-postgres`; `hecate-mysql` binds `sqlx` with its MySQL feature only.
- One package and one native crate per database. A crate shares no code with another driver's: the bridge to the reactor is
  duplicated, so that each can change library alone. The `hecate.sql` interfaces are the only common contract.
- No `unsafe` code; the library versions are pinned by `Cargo.lock`.

## Consequences

- The protocol, login and TLS code of the Lua drivers is removed; what stays here is the bridge, the type mapping, the error
  mapping and the `hecate.sql` implementation. The size was not measured: the throwaway binding is about 60 lines per database
  and 110 shared, for six types and no errors, transactions, `COPY`, notifications or TLS options.
- Database I/O no longer goes through `hecate.net`: it runs on a tokio thread that wakes the reactor. TLS is configured apart
  (rustls), cancellation and deadlines must be carried across, and names are resolved outside the reactor. ADR 0003 (transparent
  suspension) still holds for callers; `hecate.reactor` needs a public way to wait on a module's signal (today an internal).
- New third-party Rust dependencies (`tokio`, `tokio-postgres`, `sqlx`, their TLS adapters): this ADR is where they are approved.
- A toolchain, or prebuilt modules, on Linux, macOS and Windows for database users; Unix sockets in the throwaway code must be
  replaced on Windows.
- Pull requests #347 (PostgreSQL) and #356 (MySQL) are held: their Lua protocol code would be replaced.

- Known limitation (owner, 2026-12-28): PostgreSQL `numeric` is converted with `rust_decimal`, which holds about 28 significant
  digits, no `NaN` and no infinity (the Lua driver keeps the server's text, whatever its length). Such a value must fail with
  an error, never be rounded; a test must show it.

## Verification

The conformance suite of `hecate.sql` and the integration tests against real servers stay the contract of each driver;
`cargo` audit of the dependencies; the benchmarks of the spike repeated on the finished drivers.
