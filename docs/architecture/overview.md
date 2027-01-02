# Architecture overview

## Layers

Packages are organised in layers. **A package may depend only on packages of a lower
or the same layer** (or, for the data and tooling groups, on the layers listed). Cycles are
forbidden and checked in CI.

<!-- gen-dependency-graph:begin -->
```mermaid
flowchart TB
  subgraph L0[Layer 0 — Foundation]
    core
    unicode --> core
    unicode --> unicode-data
    unicode-data
  end
  subgraph L1[Layer 1 — Runtime]
    json --> core
    log --> json
    log --> reactor
    net --> reactor
    reactor --> core
  end
  subgraph L2[Layer 2 — Protocol]
    http --> log
    http --> net
    router --> core
    schema --> json
    websocket --> http
  end
  subgraph L3[Layer 3 — Framework]
    config --> schema
    container --> core
    kernel --> config
    kernel --> container
    kernel --> http
    kernel --> openapi
    openapi --> router
    openapi --> schema
    security --> kernel
    template --> kernel
  end
  subgraph D[Data]
    migration --> sql
    mongodb --> net
    mysql --> sql
    orm --> schema
    orm --> sql
    postgresql --> sql
    query --> core
    redis --> net
    sql --> log
    sql --> net
    sql --> query
    sqlite --> sql
    sqlserver --> sql
  end
  subgraph T[Tooling]
    cli --> log
    cli --> schema
    doc --> json
    doc --> reactor
    doc --> unicode
    test --> kernel
  end
  subgraph M[Meta]
    hecate --> kernel
  end
```
<!-- gen-dependency-graph:end -->

The graph is generated from the rockspecs by `gen-dependency-graph`; edges implied by other edges are omitted. Each package's
README lists its exact dependencies: `http` declares `core`, `reactor`, `net`, `json` and `log` (the graph shows only `net` and `log`, which imply the others); `doc` declares `core`, `reactor`, `json` and `unicode` (the graph shows `json`, `reactor` and `unicode`; `core` is implied by them). `unicode` and `unicode-data` are in layer 0 next to `core` ([ADR 0032](../adr/0032-unicode-normalisation-packages.md)): no I/O and no reactor, so that `schema` and `router` may use them.

## Naming

- Directory: `packages/<name>/`
- Rock: `hecate-<name>` (the meta-rock is `hecate`)
- Lua module root: `hecate.<name>` (e.g. `require "hecate.router"`)
- A name is lowercase words (letters and digits) joined by single hyphens. In a multi-word name the module root
  replaces each hyphen with an underscore, because `hecate.unicode-data` cannot be written as a field access and a
  module inside `hecate.unicode` would make two rocks share one directory: the package `unicode-data` has the rock
  `hecate-unicode-data` and the module root `hecate.unicode_data` (directory `src/hecate/unicode_data/`).
  `check-package-structure` enforces it, and `check-boundaries` reads `hecate.unicode_data` as the package
  `unicode-data` ([ADR 0032](../adr/0032-unicode-normalisation-packages.md)).
- One package is not a Lua rock: `actions` (`packages/actions/`, mirror `hecate-framework/hecate-actions`) holds the GitHub
  Actions of the project, `setup/action.yml` first ([cli-and-packaging.md](cli-and-packaging.md#generated-workflows)).
  It is outside the Lua layers and absent from the graph above: no rockspec, no module root, no `tests/`. Its README
  carries the row `| Kind | actions |`, which exempts it, explicitly, from the checks that need a rockspec (versions,
  layers, dependencies, rockspec lint and generation, CI matrix); `check-package-structure` still verifies its README,
  CLAUDE.md, agent, mirror name and `action.yml` (`tools/lib/package_kind.lua`). The `split` and `check-mirrors` tasks
  treat it like any package: its content is the whole directory.
- The rock version of a package is the lockstep `VERSION` ([ADR 0005](../adr/0005-single-brand-monorepo-lockstep-versioning.md)),
  except `hecate-unicode-data`, whose version is the Unicode version followed by a revision (`18.0.0-1`) and which is
  released on the Unicode schedule.
- The meta-module `hecate` re-exports the framework surface (controllers,
  routes, problem details) so that typical application code needs one `require`. It does not
  re-export the object-model entry points: applications declare classes with `core.class`
  from `hecate.core` ([OQ-57](../open-questions.md), resolved).

## Native code policy

Hecate is Lua-first. Native code is used only where Lua cannot reach the required
performance or system access:

| Need | Native component | Decision |
|---|---|---|
| Asynchronous I/O | libuv through luv | ADR 0002 |
| HTTP/1.1 parsing | llhttp | [ADR 0019](../adr/0019-http-parser-llhttp.md) |
| JSON | yyjson decoder (C), serde_json encoder (Rust) | [ADR 0020](../adr/0020-json-yyjson-decoder-serde-encoder.md), [ADR 0021](../adr/0021-rust-native-modules.md) |
| TLS | rustls through mlua | ADR 0021 |
| PostgreSQL | `tokio-postgres`, in a Rust native module (`packages/postgresql/native`) | [ADR 0037](../adr/0037-database-drivers-bind-rust-libraries.md) |
| MySQL, MariaDB | `sqlx`, in a Rust native module (`packages/mysql/native`) | ADR 0037 |
| SQLite | `rusqlite` with the bundled SQLite, in a Rust native module (`packages/sqlite/native`) | data-access.md, [ADR 0038](../adr/0038-sqlite-binds-rusqlite.md) |
| Cryptography (SHA-256, HMAC; hashing for authentication protocols) | libsodium through `luasodium`; PBKDF2 written in Lua over its HMAC-SHA-256 | [ADR 0030](../adr/0030-luasodium-for-cryptography.md), OQ-45 (resolved); no package depends on it yet |
| Documentation generator (Markdown, syntax highlighting) | comrak and syntect with two-face, in a Rust native module (`packages/doc/native`) | [ADR 0022](../adr/0022-doc-dependencies.md) |
| The `hecate` executable | a C host that embeds Lua 5.5, LuaRocks and the native modules | [ADR 0029](../adr/0029-executable-is-the-lua-5.5-interpreter.md) |

C code is C11, compiled with warnings as errors, tested under AddressSanitizer and
UndefinedBehaviorSanitizer on Linux, and must build with MSVC on Windows.

The wire protocols of Redis, MongoDB and TDS are implemented in Lua on top of `hecate.net`:
they then cooperate with the reactor transparently and need no per-platform builds. The
PostgreSQL, MySQL, MariaDB and SQLite drivers bind established Rust libraries instead
([ADR 0037](../adr/0037-database-drivers-bind-rust-libraries.md), [ADR 0038](../adr/0038-sqlite-binds-rusqlite.md)).

## Request lifecycle

```mermaid
sequenceDiagram
  participant R as reactor
  participant H as http.Server
  participant K as kernel.Application
  participant Rt as router
  participant F as filters
  participant A as action
  R->>H: connection readable
  H->>H: parse request (llhttp)
  H->>K: serve(request) in a new coroutine and request scope
  K->>F: enter the global filters
  F->>Rt: match(method, path) (inside the global filters)
  Rt-->>F: route + path parameters (or 404 / 405 / 400 / OPTIONS)
  F->>F: module, controller and route filters of the matched route
  F->>K: coerce and validate parameters and content (schema), innermost
  K->>A: invoke action (controller method or function)
  A-->>F: value, Response or problem
  F-->>K: result
  K->>K: serialise representation, validate response (development/test)
  K-->>H: Response
  H-->>R: write (suspends until flushed)
```

The global filters wrap the routing step, so the `404`, `405`, `400` and automatic `OPTIONS`
answers pass through them. The filters of a feature module apply only to the routes of that
module, and the controller and route filters come after them. The inputs of the request
(path, query, header fields, cookies and content) are coerced and validated after all the
filters, just before the action (OQ-114): a filter sees the request before its validation, and
a request that fails it still passes through the filters on its way back as a `422` problem
response. See [http-and-routing.md](http-and-routing.md).

Every request runs in its own coroutine inside a **scope** (structured concurrency):
computations forked during the request are cancelled when the request completes or is
aborted. See [concurrency.md](concurrency.md).

## Boot sequence

1. Load configuration (layers, environment), validate it against its schema
   ([configuration.md](configuration.md)). The application's caller does it, with `hecate.load_configuration`
   (`kernel.load_configuration`) or `config.load`, and passes the result as the `configuration` option: the
   `main.lua` of a project does it, and `hecate serve` runs that file (`--env` sets the environment through
   `HECATE_ENV`). `Application:boot()` applies the configuration but does not load it.
2. Build the container graph; detect missing bindings and cycles.
3. Load modules; collect controllers and route modules; build the route table.
4. Compile schemas; verify that every route's schemas are well-formed and that every
   controller action exists (interface conformance).
5. Compile the router (radix tree). The OpenAPI document is built later, at its first request.
6. Start workers and listen.

Any failure in steps 1–5 aborts the boot with a precise diagnostic. Nothing is
validated lazily at the first request.
