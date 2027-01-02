---
description: The vocabulary of hecate, taken from the academic literature, and the terms it replaces.
order: 1
---

<!-- Public version of docs/glossary.md, adapted for the website (the name is never
     capitalised, links point to the repository, internal references are dropped, the tables
     are lists). Keep it in step with the source. -->

# Glossary

This page says what each word of hecate means. Read it when a term in a guide, in the code reference or in an error
message is new to you, or when you wonder why hecate says "future" and not "promise". Each entry gives the meaning, the
source of the word and, when hecate avoids a popular word, what it says instead. Words are grouped by theme: jump to
the theme in the menu. The guide pages explain the ideas behind the words; start with
[Key concepts](../guide/discover/key-concepts.md) if you want the picture before the vocabulary.

hecate names things after the academic literature rather than after the idioms of other
languages ([ADR 0004](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0004-academic-vocabulary.md)). This glossary is **mandatory**
for public APIs, documentation and internal code.

## Rules

1. Prefer the term established in the literature over a term popularised by a language
   or framework (`future`, not `promise`; `fork`/`join`, not `spawn`/`all`).
2. **Standards win.** When an RFC or a specification we implement defines a term, use
   it: HTTP semantics (RFC 9110), problem details (RFC 9457), JSON Pointer (RFC 6901),
   URI templates (RFC 6570), JSON Schema 2020-12, OpenAPI 3.1, SQL.
3. When a theoretical term collides with a widely known practical meaning (relational
   algebra *selection* versus SQL `SELECT`), use the theoretical term and document the
   correspondence prominently (see "Relational algebra and SQL" below).
4. **Configuration, option, key; never "setting".** The configuration is the validated tree a process boots with, a
   key is one entry of it, an option is an argument of a function or a command. A name that a product or a standard
   gives its own thing keeps it (rule 2). "Expectation" and "hook" are not used either.
5. Identifiers are English, `snake_case` for functions, methods, fields and modules,
   `PascalCase` for classes, interfaces and traits.

## Concurrency

- **coroutine**: Lua's native, asymmetric, stackful coroutine; the unit of execution.
  *Source:* de Moura & Ierusalimschy, *Revisiting Coroutines* (2009). *Instead of:* fiber, green thread.
- **reactor**: Event demultiplexer dispatching I/O readiness/completion to handlers.
  *Source:* Schmidt, *Reactor* pattern (1995). *Instead of:* event loop (acceptable in prose).
- **future**: Placeholder for a value produced by a concurrent computation.
  *Source:* Baker & Hewitt (1977); Friedman & Wise (1976). *Instead of:* promise, task.
- **fork**: Start a concurrent computation, returning a future.
  *Source:* Conway (1963). *Instead of:* spawn, go, launch.
- **spawn**: Start an operating-system process (`reactor.spawn`); never a coroutine, which is a `fork`.
  *Source:* POSIX `posix_spawn`; ADR 0023. *Instead of:* spawn for a coroutine.
- **join**: Wait for one or several futures.
  *Source:* Conway (1963). *Instead of:* await all, gather, Promise.all.
- **select**: Wait for the first of several alternatives to become ready.
  *Source:* Hoare, CSP (1978); Dijkstra, guarded commands (1975). *Instead of:* race, any.
- **deadline**: Absolute bound on the completion of a computation. `reactor.deadline` accepts a deadline as an instant (`reactor.at`) or as a relative duration.
  *Instead of:* timeout, for an instant.
- **timeout**: Relative duration in seconds that bounds an operation. An option or argument that takes only a duration is named `…_timeout` (`handshake_timeout`), never `…_deadline`.
  *Instead of:* deadline, for a duration.
- **stream**: Ordered sequence of bytes read, written and closed in order, over a file, a connection or another stream.
  *Source:* Ritchie, *A Stream Input-Output System* (1984). *Instead of:* socket (for transports that are not sockets), channel (a channel carries values between coroutines).
- **back-pressure**: A producer suspends while its consumer is slower, instead of buffering without bound.
  *Source:* *Reactive Streams* specification (2015). *Instead of:* throttling, rate limiting.
- **half-close**: Ending one direction of a connection while the other stays usable (`shutdown`)
  *Source:* RFC 9293, section 3.6.
- **primary**: The process that starts, supervises and, for some strategies, feeds the workers (in `test.run_parallel`, the process that runs the test files in workers and replays their events)
  *Source:* Buschmann et al., *Pattern-Oriented Software Architecture* vol. 1 (1996), Master-Slave pattern. *Instead of:* master, coordinator, parent (for the operating-system relation, "parent process" is accepted).
- **worker**: A process with its own reactor that does the work the primary hands to it (it serves requests; in `test.run_parallel` it runs one test file); workers share nothing.
  *Source:* Buschmann et al. (1996), Master-Slave pattern. *Instead of:* slave, child process (for the operating-system relation).
- **message pipe**: A framed connection between two processes that carries string messages and, optionally, a stream handle (`reactor.ipc`). Not to be confused with `PipeStream`, a local stream socket (Unix-domain socket, named pipe on Windows)
  *Source:* POSIX `pipe(2)`; ADR 0023. *Instead of:* channel (reserved for communication between coroutines).
- **hand-over**: The primary passes an accepted connection to a worker through the message pipe (`round_robin` listening strategy; `hand_over`, `HandOverTarget`, `HandOverListener`)
  *Source:* ADR 0023. *Instead of:* dispatch, pass, forward.
- **peer**: The remote end of a connection (`peer_address`) or of a message pipe (`Peer`)
  *Source:* RFC 9293. *Instead of:* remote (in "remote address"), client (when the role is unknown).
- **listening strategy**: How the workers obtain connections: `reuseport` or `round_robin` ([ADR 0023](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0023-multi-process-serving.md))
  *Instead of:* cluster mode.
- **computation**: A running unit of the scheduler: a coroutine started by `fork` or `detach`, or the main coroutine; what a scope owns and a future stands for.
  *Instead of:* task.
- **suspension point (suspend)**: A call at which the running coroutine yields to the reactor: every I/O operation and every waiting primitive of `hecate.reactor` (`join`, `select`, `sleep`, `scope`, `deadline`, channel and lock operations; `fork`, `detach`, `with_ambient` and `ambient` only require a managed coroutine). A suspended call does not block the reactor.
  *Instead of:* blocking, async.
- **cancellation**: Cooperative request to stop a computation.
  *Instead of:* abort, kill.
- **scope**: Structured-concurrency region owning forked computations.
  *Source:* Sústrik (2016); Smith, *nursery* (2018). *Instead of:* task group, nursery.
- **ambient context**: The immutable key-value bindings visible to a running computation and inherited, as they are at the moment of the call, by the computations it forks or detaches (`reactor.with_ambient`, `reactor.ambient`). An exception to explicit passing, for cross-cutting values.
  *Source:* [ADR 0025](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0025-ambient-context.md); Swift task-local values; Java `ScopedValue`. *Instead of:* thread-local, context variable, MDC.
- **ambient binding**: One key bound to one value while a call to `with_ambient` runs; it shadows an outer binding of the same key and disappears when the call returns or raises.
  *Source:* ADR 0025.
- **ambient key**: The identity of a binding: any non-nil value, a module-private table by convention, so that two packages cannot collide.
  *Source:* ADR 0025.
- **logger context**: The fields a `Logger` adds to every record (`context` option, `with_context`); it wins over the ambient context.
  *Instead of:* MDC.
- **bound log fields**: The fields bound by `log.bind` in the ambient context, which the default `context_provider` of a logger reads.
  *Source:* ADR 0025.
- **request context**: The values bound in the ambient context around the serving of one request: the request id (`kernel`, with `log.bind`), possibly the principal (`security`) and a deadline budget; planned, not implemented.
  *Source:* ADR 0025.
- **channel**: Communication of values between coroutines.
  *Source:* Hoare, CSP (1978). *Instead of:* queue (when used for communication).
- **semaphore**: Counting synchronisation primitive.
  *Source:* Dijkstra (1965). *Instead of:* limiter.
- **mutex**: Mutual exclusion lock.
  *Source:* Dijkstra (1965). *Instead of:* lock (acceptable in prose).
- **monitor**: Mutex with condition variables.
  *Source:* Hoare (1974); Brinch Hansen (1973).
- **condition**: Condition variable attached to a monitor.
  *Source:* Hoare (1974). *Instead of:* event, signal.

## Security

- **authentication**: Establishing which party a request comes from.
  *Source:* RFC 9110, section 11. *Instead of:* login (as a noun for the mechanism).
- **authorisation**: Deciding whether that party may do what it asks.
  *Source:* NIST SP 800-162. *Instead of:* permission check, guard.
- **principal**: The identity a request was authenticated as.
  *Instead of:* user, identity object.
- **scope (of a principal)**: A named permission granted to a principal. The other meaning of *scope* is that of structured concurrency.
  *Source:* RFC 6749, section 3.3.
- **claim**: A statement about a principal, as a token carries it.
  *Source:* RFC 7519.
- **policy**: A function of the principal and the request that grants or refuses.
  *Source:* NIST SP 800-162. *Instead of:* rule, voter, guard.
- **session**: State the server keeps for a principal between requests, named by a cookie.
  *Source:* OWASP ASVS V7.

## Object model and architecture

- **class**: Template for objects with shared behaviour.
- **trait**: Reusable set of methods composed into a class with explicit conflict resolution.
  *Source:* Schärli, Ducasse, Nierstrasz, Black (2003). *Instead of:* mixin (unless linearised mixins are meant), concern.
- **interface**: Set of required method signatures, checked for conformance.
  *Instead of:* protocol (acceptable), contract (reserved for API contracts).
- **finalisation**: Step that resolves trait composition and interface conformance, then flattens members into the class table.
  *Source:* Schärli et al. (2003). *Instead of:* build, seal, compile.
- **conformance**: A class provides every method an interface requires.
  *Instead of:* compliance.
- **superclass**: Class from which a class inherits (single inheritance)
  *Instead of:* parent class, base class.
- **enumeration**: Closed named set of values.
  *Instead of:* enum.
- **cause chain**: Errors linked by `cause`, rendered by `__tostring`.
- **precondition**: What the caller of an operation must ensure: valid arguments and an object in a state that allows the operation. A broken one is a programmer error and raises a `PreconditionError`: an `ArgumentError` for a wrong argument, a `StateError` for an object in the wrong state (closed, already serving, not prepared)
  *Source:* Meyer, *Object-Oriented Software Construction* (1988), Design by Contract. *Instead of:* illegal state, invalid operation (for a state error).
- **inversion of control**: The framework calls user code.
  *Source:* Fowler (2004).
- **container**: Object that resolves and constructs dependencies.
  *Source:* Fowler (2004). *Instead of:* service locator (an anti-pattern, not a synonym).
- **service**: An object registered in the container and resolved by it.
  *Source:* Fowler (2004). *Instead of:* bean, provider.
- **service scope**: The region in which a `scoped` service has one instance (`Container:open_scope`); the kernel opens one per request as `request.services`. Not a reactor scope.
  *Instead of:* request scope, scope (alone, which names the structured-concurrency region).
- **action**: The function that serves a request: a controller method, a route function, or the function given to `http.Server`; what filters wrap. "Handler" is reserved for I/O completion handlers of the reactor.
  *Instead of:* handler.
- **controller, route module, feature module**: The two route declaration styles (a class of actions, or `hecate.routes(name)`) and the kernel's grouping of them into a feature module ([ADR 0006](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0006-declarative-routes-as-runtime-data.md))
  *Source:* ADR 0006. *Instead of:* router group, blueprint, plugin; "module" alone, which is ambiguous with a Lua module.
- **chain of responsibility**: Ordered handlers around an action.
  *Source:* Gamma et al. (1994). *Instead of:* middleware stack.
- **filter**: One element of the chain around an action.
  *Instead of:* middleware.
- **composition root**: Single place where the object graph is assembled.
  *Source:* Seemann (2011). *Instead of:* bootstrap file.
- **entity**: A class whose instances have an identity and are persisted by a data mapper.
  *Source:* Evans (2003). *Instead of:* model, record.
- **value object**: Immutable object compared by value.
  *Source:* Evans (2003). *Instead of:* DTO (when immutability is meant).
- **representation**: The transferable form of a resource state.
  *Source:* Fielding (2000); RFC 9110. *Instead of:* DTO, view model.

## Data

- **relation**: Set of tuples over a heading of attributes.
  *Source:* Codd (1970). *Instead of:* table (in the ORM API; "table" stays correct for SQL DDL).
- **tuple**: Element of a relation.
  *Source:* Codd (1970). *Instead of:* row, record.
- **attribute**: Named, typed component of a heading.
  *Source:* Codd (1970). *Instead of:* column, field (in mapping metadata).
- **predicate**: Boolean condition over tuples.
  *Source:* Codd (1970). *Instead of:* where clause.
- **projection (π)**: Restriction to a subset of attributes.
  *Source:* Codd (1970). *Instead of:* select columns.
- **selection / restriction (σ)**: Restriction to tuples satisfying a predicate.
  *Source:* Codd (1970). *Instead of:* where / filter.
- **join (⋈)**: Combination of relations on a predicate.
  *Source:* Codd (1970).
- **derived table**: A query made a relation by giving it an alias, `relation(query, { alias })`; its attributes keep the names the query gives and are qualified by the alias.
  *Source:* ISO/IEC 9075-2 (derived table); Codd (1970), rename. *Instead of:* inline view, subquery in `FROM`.
- **common table**: A named query, defined apart from its use, that another query reads as a relation (`common_table`, `with`); a recursive one declares its attribute names and `query` never evaluates it.
  *Source:* ISO/IEC 9075-2 (with clause). *Instead of:* CTE (as a name; "common table expression" is the SQL term).
- **aggregate**: A value computed over the tuples of a group, or of the whole input without grouping (`count`, `sum`, `average`, `minimum`, `maximum`); it is refused in a selection, a join condition and a grouping key.
  *Source:* ISO/IEC 9075-2 (set function). *Instead of:* aggregation function, aggregate function.
- **sub-query**: A query used as a value or as a predicate inside another query (`scalar`, `exists`, `in_query`); it may read the attributes of the query around it.
  *Source:* ISO/IEC 9075-2 (subquery). *Instead of:* nested select, inner query.
- **bound parameter**: A literal that a statement carries apart from its text: a `parameter` node that a translator binds, in the order it documents, and that the driver sends, never written into the text and never escaped.
  *Source:* ISO/IEC 9075-2 (dynamic parameter). *Instead of:* interpolated value; placeholder (for the mark in the text).
- **constant**: The literal of a database-schema definition (a default, a check): a definition binds nothing, so `query` validates the value and the translator writes it inline, escaped.
  *Source:* ISO/IEC 9075-2 (default clause, check constraint). *Instead of:* literal, bound value (in a definition).
- **statement**: A node that changes the data (`insert`, `update`, `delete`) or the database schema (a definition); it is not a query, so no operator, join, sub-query or common table accepts it, and `statement:check()` refuses it while it is incomplete.
  *Source:* ISO/IEC 9075-2. *Instead of:* command; query (for a statement that changes data).
- **evaluator**: What turns a tree into something runnable (`hecate.query.Evaluator`): an SQL translator, later one over lists; it names itself, reports its `capabilities()`, says what it `supports` and `compile`s a tree into a plan.
  *Source:* [ADR 0036](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0036-query-evaluators.md). *Instead of:* engine, driver; "translator" stays correct for the SQL evaluators.
- **plan**: The immutable result of `compile`: the bound values in the order in which the evaluator binds them and what the evaluator needs to run them (for SQL, the text; over lists, a closure pipeline); compiled once, run many times.
  *Source:* [ADR 0036](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0036-query-evaluators.md). *Instead of:* prepared statement (in general), query (for the result).
- **data mapper**: Moves data between objects and a database, keeping them independent.
  *Source:* Fowler, *PoEAA* (2002).
- **unit of work**: Tracks changes during a business transaction and commits them atomically.
  *Source:* Fowler, *PoEAA* (2002). *Instead of:* session, entity manager.
- **identity map**: Ensures each tuple is loaded once per unit of work.
  *Source:* Fowler, *PoEAA* (2002). *Instead of:* cache.
- **repository**: Collection-like access to aggregates.
  *Source:* Evans (2003); Fowler (2002). *Instead of:* DAO.
- **database schema**: The relations, constraints and indexes of a database (SQL DDL); not a `hecate.schema` type declaration.
  *Source:* ISO/IEC 9075. *Instead of:* schema (alone, in data access).
- **migration**: Versioned, reversible transformation of the database schema.
- **connection pool**: Bounded set of reusable connections.

### Relational algebra and SQL

| Relational algebra (hecate API) | SQL |
|---|---|
| `projection` | `SELECT a, b` |
| `selection` (also `restriction`) | `WHERE ...` |
| `join` (⋈) | `JOIN ... ON ...` |
| `rename` (ρ) | `AS` |
| `union`, `intersection`, `difference` | `UNION`, `INTERSECT`, `EXCEPT` |
| `grouping` (γ), `having` | `GROUP BY`, `HAVING` |

This table appears at the top of the `query` and `orm` reference pages.

## Types and validation

- **refinement type**: A base type restricted by predicates (`integer` with `minimum = 1`)
  *Source:* Freeman & Pfenning (1991). *Instead of:* constrained type, validator.
- **sum type / tagged union**: Value that is exactly one of several variants.
  *Instead of:* discriminated union (acceptable, OpenAPI term).
- **product type**: Record of named components.
- **coercion**: Conversion of a textual input to a typed value.
  *Instead of:* casting, parsing (when coercion is meant).
- **schema**: Declaration of a type usable for validation, coercion and contract emission.
  *Source:* JSON Schema 2020-12. *Instead of:* model, DTO.
- **violation**: One reason a value does not conform to a schema, with its JSON Pointer path, a code and a message; `validate` collects them all.
  *Source:* RFC 6901. *Instead of:* error (for one reason), failure.
- **class-bound schema**: The schema of a class, returned by its class-level `schema()` and named by `schema.of(Class)`; the class owns the schema name, and `build` makes an instance of it.
  *Source:* [ADR 0006](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0006-declarative-routes-as-runtime-data.md). *Instead of:* model, DTO.
- **presence set**: The names of the attributes that were present in the content from which an instance was built, explicit `null` included (`schema.sent`); it tells unchanged from cleared in a PATCH.
  *Instead of:* dirty flags, `json.null` as an attribute value.
- **work budget**: The fixed number of steps one `validate`, `coerce` or `build` call may spend before it ends with a `complexity_limit` violation.
  *Instead of:* timeout, for a count of steps.
- **validator**: The compiled check of a schema, a closure made at declaration that appends violations; internal, never the name of a type or of a public object.
  *Instead of:* a synonym of refinement type or schema.
- **build**: `Schema:build`: validate decoded content, then make the instance of each class-bound part (without calling `init`)
  *Instead of:* construct, hydrate, deserialise.
- **Representable**: Interface of a class whose instances have a representation, declared once by the class-level `schema()` that the interface requires (`schema.Representable`); `schema.of` refuses a class that does not declare it.
  *Source:* Fielding (2000); RFC 9110. *Instead of:* DTO, view model.
- **represent**: `Schema:represent`: convert an instance to the plain values of its representation, to be encoded as JSON.
  *Source:* RFC 9110. *Instead of:* serialise.
- **fail-fast mode**: The mode in which a validator stops at its first violation and builds no detail; a `union` uses it to decide its alternatives.
  *Instead of:* short-circuit mode.
- **minor units**: The smallest unit of a currency (cents), held in an integer instead of a decimal fraction.
  *Source:* ISO 4217. *Instead of:* decimals, for money.
- **union (sum type)**: The `union` constructor of `schema` is a sum type (`anyOf`); it is not the relational `UNION` of the query builder (see the SQL table above), and the context says which is meant.
  *Source:* JSON Schema 2020-12 section 10.2.1.2.

Schema keywords follow JSON Schema 2020-12 vocabulary in `snake_case`: `minimum`,
`maximum`, `exclusive_minimum`, `multiple_of`, `min_length`, `max_length`, `pattern`,
`format`, `min_items`, `max_items`, `unique_items`, `enum`, `const`.

## HTTP

Terms from RFC 9110 are used as defined: *resource*, *representation*, *method*,
*status code*, *field* (header field), *content* (message body), *media type*.
Errors are *problem details* (RFC 9457; `hecate.problem.*` is the namespace). Path parameters follow URI Template syntax
(RFC 6570, level 1 subset).

- **origin**: The scheme, host and port of a URL: the key of the client's connection pool and the unit of the same-origin rule for redirects.
  *Source:* RFC 6454; RFC 9110 section 4.3.1. *Instead of:* site, domain.
- **head**: The start line and the fields of a message, up to and including the empty line (a request head, a response head)
  *Source:* RFC 9112 section 2.1 ("message head"). *Instead of:* header (the word names a single field only in prose about fields), preamble.
- **persistent connection**: A connection kept open for several messages (keep-alive)
  *Source:* RFC 9112 section 9.3. *Instead of:* keep-alive connection (acceptable in prose).
- **pipelining**: Several requests sent on a connection without waiting for the responses, answered in request order.
  *Source:* RFC 9112 section 9.3.2. *Instead of:* batching.
- **lease**: The right to use one connection of a pool for one exchange, held until its response content is read or closed.
  *Source:* Gray and Cheriton (1989). *Instead of:* ticket, checkout token.
- **path template**: A route's path with parameters: literal segments, parameters `{id}` (a whole segment, or one expression with literal text around it) and a last-segment wildcard `{path...}`; a subset of RFC 6570 level 1.
  *Source:* RFC 6570 section 1.2. *Instead of:* route pattern, URL pattern.
- **route table**: The list of route declarations a router compiles at boot, and that introspection gives back.
  *Source:* [ADR 0006](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0006-declarative-routes-as-runtime-data.md). *Instead of:* routing table, URL map.
- **dot segment**: A path segment `.` or `..`, resolved before routing.
  *Source:* RFC 3986 section 3.3, section 5.2.4. *Instead of:* relative segment.
- **grace period**: The time `Server:shutdown` lets requests in flight finish before cancelling them.
  *Source:* [ADR 0023](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0023-multi-process-serving.md). *Instead of:* drain timeout (that is the unread-content drain of a response).

## Configuration

- **configuration**: The immutable, validated key-value tree a process is booted with, merged from layers (`hecate.config`); its accessor `secrets()` returns the dotted paths of its secret keys, sorted.
  *Source:* The Twelve-Factor App, factor III. *Instead of:* settings, options (an `options` table is an argument of a call).
- **configuration layer**: One source of the merge, in increasing precedence: schema defaults, `config/default.lua`, `config/<environment>.lua`, environment variables, secret files.
  *Instead of:* profile (for a layer), override.
- **environment**: The name of the deployment profile (`development`, `test`, `production`) that selects `config/<environment>.lua` (default `production`)
  *Source:* factor III. *Instead of:* stage, mode.
- **secret file**: A file that holds the value of one secret key, as a container platform mounts it.
  *Instead of:* key file.
- **environment variable**: A named text value of the process environment (`HECATE_DATABASE__PORT`); layer 4 of the configuration, its name derived from the path of a leaf; `<PREFIX>_ENV` names the environment.
  *Source:* factor III. *Instead of:* env var, flag.
- **leaf**: A declared key that is not an `object`: a scalar, an enumeration or an array; the unit that an environment variable or a secret file can supply.
  *Instead of:* setting, option.
- **`Section`, `List`**: The frozen values of a configuration: a `Section` holds an object or a map, a `List` an array (also when empty); a write raises `ConformanceError`.
  *Instead of:* table, dict, map (for the frozen object).
- **secret object**: The wrapper of the value of a secret key (`hecate.log.Secret`, else `hecate.config.Secret`): `tostring` gives `[redacted]` and `reveal()` gives the value.
  *Instead of:* masked value, sensitive string.
- **framework keys**: The keys that every configuration declares, `logging.*`, `limits.max_depth`, `errors.expose_details`, `requests.inputs`, `server.*` and `cors.*`, which an application cannot redeclare.
  *Instead of:* built-in settings, core options.

## Documentation

- **audience**: The kind of reader a documentation site is written for: `user` or `maintainer`. Each audience is a content tree of its own, `<guides_dir>/<audience>/`, built into its own documentation site; a page has no audience key, its audience is the tree it lies in. A second axis next to the Diátaxis type, which sorts pages by what they do for the reader.
  *Source:* Diátaxis. *Instead of:* persona, role, level.
- **user documentation**: The pages for the `user` audience: how to build, run and operate an application on the public API, with the concepts and the public extension points that help. "User" here is the reader of the application's documentation, distinct from the person who writes a hecate project (who is a maintainer of that project)
  *Instead of:* end-user documentation, public documentation.
- **maintainer documentation**: The pages for the `maintainer` audience: how to change hecate or the project itself (architecture, ADRs, internals, CI and release, the reference of `*.internal` modules)
  *Instead of:* internal documentation, developer documentation, contributor docs.
- **guide**: A hand-written Markdown page of a content tree (`<guides_dir>/<audience>/<locale>/*.md`), as opposed to a generated page. Its origin is meant, not its Diátaxis type (tutorial, how-to, explanation, reference)
  *Instead of:* doc page (for a hand-written page), manual.
- **documentation site**: The static site that `hecate.doc` builds from one audience tree (`<guides_dir>/<audience>/`) into its own directory, `<out>/<audience>/`: two audiences are two documentation sites, never one site with two parts. "Site" here is never an origin, which is the scheme, host and port of a URL.
  *Instead of:* docs site, website (the website is `website/`, the documentation site of the framework), portal.
- **generated page**: A page that `hecate.doc` writes into the content tree and marks as generated (`generated: true`, a header comment); it is never edited by hand and is replaced at each build.
  *Instead of:* auto-generated doc, stub.
- **licences page**: The generated page `third-party-licences.md` that lists the rocks of an installed tree with their licences and what the site bundles (`licences_page`)
  *Instead of:* credits page, NOTICE page, attributions.
- **time complexity, space complexity**: The asymptotic number of steps, and of memory, that a function needs as a function of quantities the caller can see (arguments, results). Each public function states them in a complexity block at the end of its documentation, worst case unless qualified `amortised` or `expected`; the work of an external system and the body of a callback are not counted.
- **code reference**: The reference of Lua modules, classes and functions generated from LuaLS annotations (`reference/<package_name>/`); it documents Lua code and no HTTP route.
  *Source:* ADR 0012. *Instead of:* API docs, API reference.
- **API reference**: Reserved for the reference of the HTTP API, which is the OpenAPI contract: `hecate.doc` does not produce one (the contract is served by `openapi` and a viewer is the user's own wiring)
  *Source:* OpenAPI 3.1; ADR 0012 (amended 2026-11-19), ADR 0022. *Instead of:* code reference (for Lua code).

## Logging

Severities follow RFC 5424: `emergency`, `alert`, `critical`, `error`, `warning`,
`notice`, `informational`, `debug`.
A *severity* is the urgency of a record; a logger records the severities at least as urgent as its own
`severity` option (never "level" or "threshold").

A *named severity* is an entry of `logging.severities`: the severity of the logger whose `name` is that key, matched exactly
(never "per-logger level").

## Testing

xUnit terms (ADR 0008, `docs/architecture/testing.md`) and the terms of property-based testing.

- **test case**: A class whose `test_*` methods are tests (`test.Case`)
  *Source:* Meszaros, *xUnit Test Patterns* (2007). *Instead of:* test class, spec.
- **test suite**: The cases loaded from one test file; the unit of reporting (`suite_started`)
  *Source:* Meszaros (2007). *Instead of:* test group.
- **fixture**: The state a test sets up before it runs; in `test.boot`, the container overrides of a booted application.
  *Source:* Meszaros (2007). *Instead of:* context, scenario.
- **fake**: A working substitute of a service, bound over the real one in a test (a test double)
  *Source:* Meszaros (2007). *Instead of:* mock, stub, spy.
- **assertion**: A check a test makes; a failed one raises `AssertionFailure`.
  *Source:* Meszaros (2007). *Instead of:* expectation, matcher.
- **lifecycle methods**: `set_up`, `tear_down`, `set_up_case` and `tear_down_case` of a test case.
  *Source:* Meszaros (2007). *Instead of:* hooks, before and after.
- **runner**: Executes test cases, each test in its own reactor, and reports events.
  *Source:* Meszaros (2007). *Instead of:* test harness.
- **reporter**: Consumes the events of a run: console, TAP, JUnit XML or JSON lines.
  *Source:* Meszaros (2007). *Instead of:* formatter, listener.
- **property**: A predicate that must hold for every value a generator produces.
  *Source:* Claessen and Hughes, QuickCheck (2000). *Instead of:* invariant test, fuzz test.
- **generator**: A seeded source of values valid for a schema (`test.Generator`)
  *Source:* QuickCheck (2000). *Instead of:* factory, faker.
- **seed**: The integer that fixes the sequence of a generator.
  *Source:* QuickCheck (2000). *Instead of:* random state.
- **counterexample**: A value for which a property fails.
  *Source:* QuickCheck (2000). *Instead of:* failing input.
- **shrinking**: Reducing a counterexample to a smaller one that still fails.
  *Source:* QuickCheck (2000). *Instead of:* minimisation, reduction.
- **line coverage**: The lines of the sources that ran during a run (`test.LineCoverage`, LCOV)
  *Instead of:* code coverage (accepted in prose).
