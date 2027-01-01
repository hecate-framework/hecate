---
description: How hecate is built - packages in layers with no upward dependency, Lua first and native code only where needed, the life of a request, and a boot that validates everything before serving.
order: 6
---

# Architecture and layers

*How is hecate divided into packages, and what happens between a request arriving and a boot that fails early?*

This page is the map of the project for someone who is about to change it. It starts with the smallest unit, the
package, then shows how packages are stacked in layers, where native code is allowed, how a request travels through
the stack, and what the program checks before it serves anything. Read it once before the specification of the area you
will touch. The specifications are more precise, and this page says where to find them.

```mermaid
flowchart TD
    A["1. Packages"] --> B["2. Layers"]
    B --> C["3. Lua first,<br/>native where needed"]
    C --> D["4. The life<br/>of a request"]
    D --> E["5. The boot"]
```

## 1. One framework, many packages

hecate is one framework made of packages. A *package* is a directory of the repository, `packages/<name>/`. It is
published as one *rock* (a LuaRocks package), `hecate-<name>`, and it has one Lua module root, `hecate.<name>`: you
write `require "hecate.router"` to use the `router` package.

The meta-module `hecate` re-exports what a typical application needs (`Application`, `Controller`, `routes`,
`respond`, `problem`), so that application code starts with one `require`. It does not re-export the object model:
classes are declared with `core.class` from `hecate.core`, and schemas are built with `hecate.schema`.

All packages share one object model, one error hierarchy, one logging package and one configuration. No package brings
a parallel mechanism of its own: a controller, a service and an error are all classes of `hecate.core`. When you need
a mechanism that another package already has, you reuse it.

**See more.** [Naming, in the architecture overview](../architecture/overview.md) gives the exact naming rules, including
the module root of a package whose name has a hyphen (`unicode-data` is `hecate.unicode_data`), and the one directory
of `packages/` that is not a rock (`actions`).

## 2. Layers

Packages are arranged in layers, from the foundation up. A package depends only on packages of a lower layer or of its
own layer, and never in a cycle. The repository checks it: `lua tools/run.lua check-boundaries` refuses an upward
dependency, and CI runs it.

```mermaid
flowchart TD
    M["Meta<br/>hecate"] --> F["Framework<br/>kernel, config, container,<br/>openapi"]
    T["Tooling<br/>test, doc, cli"] --> F
    D["Data<br/>query, sql, orm, drivers"] --> R
    F --> P["Protocol<br/>http, router, schema"]
    P --> R["Runtime<br/>reactor, net, json, log"]
    R --> O["Foundation<br/>core, unicode"]
```

An arrow reads "may depend on". The picture is simplified (tooling and data packages depend only on what they need, `doc` for instance on no framework package): the exact edges are in the graph of the
[architecture overview](../architecture/overview.md), which is generated from the rockspecs by `gen-dependency-graph`.

The layers, from the bottom:

- **Layer 0, Foundation**: `core` (the object model, errors, enumerations), and `unicode` with `unicode-data`
  (normalisation of UTF-8 strings). They do no input or output and use no reactor, so that any other package may use
  them ([ADR 0032](../adr/0032-unicode-normalisation-packages.md)).
- **Layer 1, Runtime**: `reactor` (the [reactor](../../../../user/en/reference/glossary/#concurrency) and its
  scheduler, timers, processes and file system), `net` (streams, TCP, UDP, pipes, name resolution, TLS), `json`
  and `log` (structured logging).
- **Layer 2, Protocol**: `http` (the HTTP/1.1 server and client), `router`, `schema` and, planned, `websocket`.
- **Layer 3, Framework**: `config`, `container` (the
  [container](../../../../user/en/reference/glossary/#object-model-and-architecture)), `kernel` (the application),
  `openapi` and, planned, `security` and `template`.
- **Data**: `query`, `sql`, the database drivers (`postgresql`, `mysql`, `sqlite`), `redis`, `orm` and `migration` are
  written; `mongodb` and `sqlserver` are planned.
- **Tooling**: `test`, `doc` and `cli`.
- **Meta**: `hecate`, the re-exports of the framework surface.

One more directory of `packages/` is outside the layers: `actions` holds the GitHub Actions of the project and is not a
Lua rock.

Not every package exists yet. Phases 0 to 3 of the [roadmap](../roadmap.md) delivered every package up to `cli`, `test`,
`doc`, `openapi` and `hecate`. The data packages (`sql`, `query`, `postgresql`, `mysql`, `sqlite`, `redis`, `migration`,
`orm`) were delivered by Phase 4. `websocket`, `security`, `template`, `mongodb` and `sqlserver` are Phase 5. The README of each
package opens with its status, and [the catalogue](https://github.com/hecate-framework/hecate/blob/main/packages/README.md)
lists them all.

Why layers? They keep each package usable on its own. `router` depends only on `core`: it compiles a route table and
matches paths, and knows nothing of HTTP connections. `http` serves requests and knows nothing of routes. `kernel`,
in the framework layer, joins them. You can use `hecate.http` without the kernel, or `hecate.schema` in a program that
is not a server. When you add a dependency, the layers tell you whether it is allowed. If it is not, the design is
wrong, not the check: move the code down, or invert the dependency.

## 3. Lua first, native code where needed

hecate is written in Lua. Native code is used only where Lua cannot reach the performance or the system access
needed:

- asynchronous I/O uses libuv, through the luv binding;
- HTTP/1.1 parsing uses llhttp;
- JSON uses the yyjson decoder (C) and the serde_json encoder (Rust);
- TLS uses rustls;
- the documentation generator uses comrak and syntect, in a Rust module;
- the `hecate` executable is a C host that embeds Lua 5.5, LuaRocks and the native modules;
- the database drivers bind established Rust libraries, each in a native module of its own: `tokio-postgres` for
  PostgreSQL, `sqlx` for MySQL and MariaDB, `rusqlite` (with SQLite bundled) for SQLite
  ([ADR 0037](../adr/0037-database-drivers-bind-rust-libraries.md), [ADR 0038](../adr/0038-sqlite-binds-rusqlite.md));
- `luasodium` is the decided dependency for cryptography ([ADR 0030](../adr/0030-luasodium-for-cryptography.md)); no
  package depends on it yet.

Only `reactor` loads luv. The other packages reach the operating system through it. The database drivers are the
exception: their library does its input and output on threads of its own, and the module wakes the reactor, so that a
caller suspends as on any other I/O. The Redis client is written in Lua on top of `hecate.net`, as the MongoDB and SQL
Server drivers are planned to be: they then cooperate with the reactor and need no build per platform.

Each native component has a decision behind it, and a new one needs an ADR. C code is C11, compiled with warnings as
errors and tested under AddressSanitizer and UndefinedBehaviorSanitizer on Linux. `lua tools/run.lua build-native
<package>` builds a native module, and you need it before running anything that decodes JSON.

**See more.** [The native code policy](../architecture/overview.md#native-code-policy) lists the components with their
decisions, including those still undecided.

## 4. The life of a request

A request travels from the reactor through the server, the filters, the router, the validation and the action, and
back.

```mermaid
sequenceDiagram
    participant R as reactor
    participant H as http.Server
    participant K as kernel
    participant F as filters
    participant A as action
    R->>H: connection readable
    H->>K: parsed request, new coroutine
    K->>F: global filters
    F->>F: route found, module and route filters
    F->>K: inputs coerced and validated
    K->>A: action runs
    A-->>K: value or problem
    K-->>H: response
    H-->>R: written
```

Three facts the picture cannot say:

- Every request runs in its own coroutine, inside a scope (the structured-concurrency region). What the request forks
  is cancelled when the request completes or is aborted.
- The global filters wrap the routing step, so the `404`, `405`, `400` and automatic `OPTIONS` answers pass through
  them. The filters of a feature module apply only to the routes of that module.
- The inputs are validated after all the filters, just before the action. A request that fails validation never
  reaches the action, and still passes through the filters on its way back, as a `422` problem response.

**See more.** The user site describes the same path step by step, from the point of view of the person who writes the
action: [The life of a request](../../../../user/en/guide/discover/life-of-a-request/). The specification is
[HTTP and routing](../architecture/http-and-routing.md); the concurrency rules are in
[concurrency](../architecture/concurrency.md).

## 5. A boot that validates everything

The [configuration](../../../../user/en/reference/glossary/#configuration) is loaded first, by
`hecate.load_configuration`: it merges its layers and validates the result against its schema, or raises.
`Application:boot()`, which `serve()` calls, then does the rest of the work that can fail before the first request.

```mermaid
flowchart TD
    C["Configuration<br/>loaded and validated"] --> M["1. Order the<br/>feature modules"]
    M --> S["2. Bind services,<br/>validate the container"]
    S --> T["3. Collect routes<br/>into one route table"]
    T --> D["4. Build the<br/>dispatcher"]
    D --> L["Listen"]
```

The four steps of `boot`:

1. Order the feature modules after the modules they require; refuse a duplicate, a cycle or a missing module.
2. Bind the services and validate the container graph: missing bindings and cycles.
3. Collect the controllers and route modules into one route table, and check that every action is a method of its
   controller.
4. Build the dispatcher: compile the router, resolve the schemas of every route, check the binding names that
   controllers declare as dependencies, and compose the filter chain of every route.

Schemas and route declarations are already checked when they are declared, as the modules that hold them load.

Any failure stops the boot with a precise error. Nothing is checked for the first time at the first request: a typo in
a binding name or a path parameter fails when you start the program, not when a client finds it. A failed boot also
changes no process-wide setting. When you add a check to the framework, put it here, and give it an error that names
what is wrong.

With several workers, the [primary](../../../../user/en/reference/glossary/#concurrency) boots the application once
before it starts any worker, so such an error is reported once. See
[Multi-process serving](../../../../user/en/guide/ship-it/multi-process-serving/).

**See more.** [The boot sequence of the overview](../architecture/overview.md#boot-sequence) adds the last step, starting
the workers and listening, and says which package does what today.

## Going further

- [Measure performance](../how-to/measure-performance.md): what to do when a change touches a hot path, and how a
  result is compared with its base.
- [The architecture specifications](../architecture/index.md): the precise rules of each area, one document per area.
- [The decision records](../adr/index.md): why each choice was made, and which ones bind you.
- [The object model](../../../../user/en/guide/down-to-the-network/object-model/): classes, traits and interfaces, the
  shared mechanism every package builds on.
- [The concurrency model](../../../../user/en/guide/concurrency-and-processes/concurrency-model/): reactor, coroutines
  and scopes, which every request runs in.
- [The HTTP model](../../../../user/en/guide/down-to-the-network/http-model/): what a request and a response are, as the
  server sees them.
