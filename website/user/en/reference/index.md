---
title: Reference
description: Where to look something up in hecate - the generated code reference of each package, the error codes, the configuration keys, the command line, the schema keywords, the query builder, the documentation tooling, the theme tokens and the glossary.
order: 0
---

# Reference

The guide teaches. The reference answers a precise question: what is the signature of this function, what does this
key accept, what does this code mean. Read it when you already know what you are looking for. If you do not yet know
how a thing works, start with the [guide](../guide/index.md) and come back here for the details.

```mermaid
flowchart TD
    Q["What do I want<br/>to look up?"] --> A["A function, a class,<br/>a module"]
    Q --> B["A word"]
    Q --> C["A key or a code"]
    Q --> D["A command or<br/>a keyword"]
    A --> A1["Code reference<br/>(one section per package)"]
    B --> B1["Glossary"]
    C --> C1["Configuration keys<br/>Error codes"]
    D --> D1["The hecate command<br/>Schema keywords<br/>Theme tokens<br/>Project documentation"]
```

## Start from your question

- **I want to know the signature of a function or a class.** Open the [code reference](#the-code-reference) of its
  package below. It is generated from the annotations of the source, so it is exact.
- **I want to know what a word means.** Open the [glossary](glossary.md). It also says which popular word hecate
  avoids, and why.
- **I want to know what a configuration key does, or how to set it from the environment.** Open the
  [configuration keys](configuration-keys.md). To learn how configuration works first, read
  [Configure an application](../guide/make-it-serious/configure-an-application.md).
- **I got an error and I want to know what it means.** Open the [error codes](error-codes.md): every error class, its
  stable code and the values of `context.reason`. For the way an application answers its clients, read
  [Map domain errors to problem details](../guide/make-it-serious/map-domain-errors-to-problem-details.md).
- **I want to know a command or an option of `hecate`.** Open [the `hecate` command](cli.md). To use the commands in
  order, read [The commands you use every day](../guide/start/create-and-run-a-project.md).
- **I want to know which constructors and options a schema accepts, or what a violation code means.** Open
  [Schema keywords and formats](schema-keywords-and-formats.md). To learn schemas first, read
  [Validate values with schemas](../guide/make-it-serious/validate-with-schemas.md).
- **I want to document my own project, or change the look of its documentation site.** Open
  [Project documentation](project-documentation.md) for the generator, then [Theme tokens](theme-tokens.md) for the
  colours, fonts and spacing you can override.

## The code reference

The code reference is generated from the LuaLS annotations of the source, one section per documented package. It
documents Lua modules, classes and functions, and no HTTP route.

- [`hecate.core`](core/index.md): object model, errors.
- [`hecate.reactor`](reactor/index.md): coroutines, futures, structured concurrency, timers,
  signals, processes, file system, TCP, UDP, pipes and name resolution.
- [`hecate.net`](net/index.md): streams, TCP, UDP, pipes, name resolution, TLS and the buffered
  layer.
- [`hecate.json`](json/index.md): encoding, decoding, markers and errors.
- [`hecate.log`](log/index.md): structured records, RFC 5424 severities, context and sinks.
- [`hecate.http`](http/index.md): the HTTP/1.1 server and client, messages, content streams, forms and problem details.
- [`hecate.router`](router/index.md): the radix-tree router, path templates, matching, reverse routing and route table errors.
- [`hecate.schema`](schema/index.md): refinement types, validation, coercion and JSON Schema emission.
- [`hecate.query`](query/index.md): the dialect-free query builder: relational-algebra operators, statements, database-schema definitions and the node contract of translators.
- [`hecate.sql`](sql/index.md): driver interfaces, connection pool, transactions and savepoints, type mapping, instrumentation and the translators to each SQL dialect.
- [`hecate.postgresql`](postgresql/index.md): the PostgreSQL driver: TLS, prepared statements, `COPY`, `LISTEN`/`NOTIFY` and cancellation.
- [`hecate.mysql`](mysql/index.md): the MySQL and MariaDB driver.
- [`hecate.sqlite`](sqlite/index.md): the SQLite driver.
- [`hecate.redis`](redis/index.md): the Redis client: commands, pipelining, transactions and publish/subscribe.
- [`hecate.orm`](orm/index.md): the data mapper: entities, unit of work, identity map, associations and repositories.
- [`hecate.migration`](migration/index.md): versioned, reversible migrations and their runner.
- [`hecate.openapi`](openapi/index.md): the OpenAPI 3.1 document assembled from the route table, its canonical encoding, lint and breaking-change diff.
- [`hecate.security`](security/index.md): bearer token and session authentication, JSON Web Token verification, authorisation by scopes and policies, and password hashing.
- [`hecate.container`](container/index.md): the inversion-of-control container, lifetimes, constructor injection, boot validation and disposal.
- [`hecate.config`](config/index.md): layered configuration validated by schemas, environment variables, secrets and the immutable `Configuration`.
- [`hecate.kernel`](kernel/index.md): the application, feature modules, controllers, route modules, filters, problem details, the supervisor and the listening strategies of multi-process serving.
- [`hecate.test`](test/index.md): the xUnit test framework: cases, suites, fixtures, assertions, the in-process HTTP client, property-based testing and coverage.
- [`hecate`](hecate/index.md): the meta-module that re-exports the framework surface for applications, and the type names that annotate them.
- [`hecate.unicode`](unicode/index.md): Unicode normalisation of UTF-8 strings, NFC and NFD, and the Unicode version in use.
- [`hecate.unicode_data`](unicode-data/index.md): the generated Unicode Character Database tables behind `hecate.unicode`, versioned by the Unicode version.
- [`hecate.doc`](doc/index.md): the documentation generator and static site builder, and the generation of a project's documentation.

## The other reference pages

Two pages are generated from the sources and the specifications:

- [Error codes](error-codes.md): every error class, its stable code, its parent and the values of
  `context.reason`.
- [Configuration keys](configuration-keys.md): the keys every configuration declares, their type,
  default, allowed values, environment variable and meaning.

Hand-written pages:

- [The `hecate` command](cli.md): every command of the executable, its options and its exit codes, and the keys of the
  manifest.
- [Schema keywords and formats](schema-keywords-and-formats.md): every constructor and option of `hecate.schema`, the
  JSON Schema keyword it emits, the supported `format` values and the violation codes.
- [The query builder](query-builder.md): the vocabulary of `hecate.query`, the relational algebra and SQL correspondence, NULL, statements, definitions and errors.
- [Project documentation](project-documentation.md): the pages generated for a user project, the LuaLS meta files, the
  theme extension points and `llms.txt`.
- [Theme tokens](theme-tokens.md): every custom property a project can override (colours in light and dark,
  highlighting, fonts, radii, spacing, sidebar width) and how to ship its own fonts.
- [Third-party dependencies](third-party-dependencies.md): everything Hecate stands on, with its version and licence, and a thank-you to the people who maintain it.
- [Glossary](glossary.md): the vocabulary used everywhere in the documentation and in the code.
- [Compatibility](compatibility.md): the Lua lines, platforms and Hecate versions that work together.

## Going further

- [Key concepts](../guide/discover/key-concepts.md): the ideas behind the words, in one page, if the reference feels
  too dense.
- [Create your first project](../guide/start/your-first-project.md): the shortest way to see these pieces working
  together.
- [Before going to production](../guide/make-it-serious/before-going-to-production.md): the checklist that sends you
  to the guide page of each operational question.
