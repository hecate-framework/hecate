---
description: A modular, contract-first web API framework for Lua 5.5.
layout: home
actions: ["Start here | guide/ | primary", "Read the reference | reference/", "Maintainer site | ../maintainer/{locale}/index.html", "Source code | https://github.com/hecate-framework/hecate"]
---

# hecate

hecate is a framework for building web APIs in Lua. You declare each route once, with the schemas of what it
receives and what it answers. hecate then validates every request, answers errors in a standard form and writes the
OpenAPI contract that your clients read. Routes, checks, errors and documentation come from one declaration, so they
do not drift apart.

```mermaid
flowchart TD
    D["One declaration<br/>route + schemas"] --> V["Validation"]
    D --> E["Error answers"]
    D --> C["OpenAPI contract"]
```

It is more than a router. hecate brings its own asynchronous runtime, HTTP server and client, configuration, logging,
test framework and documentation generator, and a command-line tool that creates and runs projects. It also has a
query builder, database drivers, an object-relational mapper and migrations. They share one way of building objects
and reporting errors.

> [!NOTE] Status
> hecate is in alpha. The runtime, HTTP, router, schemas, configuration, container, kernel, OpenAPI document, test
> framework, documentation generator, command-line tool and data access (SQL, the PostgreSQL, MySQL, MariaDB, SQLite
> and Redis drivers, the object-relational mapper and migrations) are implemented. Data access arrives with release
> 0.2.0. Security, templates and WebSocket are specified and not implemented. See the [guide](guide/index.md) and the
> generated [reference](reference/index.md). This site grows with the code.

## Principles

- **Declare once, derive the rest.** A route and its schemas are plain Lua data. Validation, the OpenAPI contract and
  error answers are computed from them, so there is no second description to keep in step.
- **One framework, not an assembly.** Every component shares the object model, the error model, the naming and the
  release cycle. You do not glue a router, a validator and a server from different authors.
- **Code that reads like sequential code.** Waiting for the network suspends the running coroutine and lets other
  requests run. There is no callback and no `await`.
- **Fail early.** Configuration, routes, schemas and dependencies are checked when the application starts, not on the
  first request.

Not sure where to begin? Read [What is hecate?](guide/discover/what-is-hecate.md).
