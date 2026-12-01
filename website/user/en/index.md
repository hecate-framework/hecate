---
description: A modular, contract-first web API framework for Lua 5.5.
layout: home
actions: ["Start here | tutorials/ | primary", "How-to guides | how-to/", "Explanation | explanation/", "Read the glossary | reference/glossary", "Source code | https://github.com/hecate-framework/hecate"]
---

# hecate

hecate is a complete ecosystem for building HTTP APIs in Lua: an asynchronous runtime, an
HTTP server, a router, schemas and validation, automatic OpenAPI contracts, a test
framework, a documentation generator, database drivers, an object-relational mapper and a
command-line tool.

> [!NOTE] Status
> The core, reactor, net, json, log, http, router, schema, container, config and kernel packages
> are implemented and documented, and so is the generator that builds this site. See the
> [how-to guides](how-to/index.md), the [explanation](explanation/index.md) and the generated
> [reference](reference/index.md). OpenAPI, the test framework, the CLI and data access are still
> specified and not implemented. This site grows with the code, package by package.

## Principles

- **One framework, not an assembly.** Every component shares the object model, the error
  model, the naming and the release cycle.
- **Contract-first.** A route and its schemas are declared once, as runtime data.
  Validation, OpenAPI contracts, API documentation and contract tests derive from it.
- **Transparent concurrency.** Actions read like sequential code; input and output
  suspend the running coroutine.
