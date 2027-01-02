# Glossary

Hecate names things after the academic literature rather than after the idioms of other
languages ([ADR 0004](adr/0004-academic-vocabulary.md)). This glossary is **mandatory**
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
4. **Configuration, option, key; never "setting".** The configuration is the validated tree a process boots with, a key is
   one entry of it, an option is an argument of a function or a command (`RunOptions`, `--jobs`). "Setting" is not used for
   any of them (decision of 2026-12-13, Phase 3 gate). A name that a product or a standard gives its own thing keeps it
   (rule 2): `.vscode/settings.json`, the LuaLS `Lua.runtime.plugin` setting. "Expectation" and "hook" are not used either
   (an assertion, a lifecycle method; the class of what `assert_error` expects is `ExpectedError`).
5. Identifiers are English, `snake_case` for functions, methods, fields and modules,
   `PascalCase` for classes, interfaces and traits.

## Concurrency

| Term | Meaning | Reference | Instead of |
|---|---|---|---|
| coroutine | Lua's native, asymmetric, stackful coroutine; the unit of execution | de Moura & Ierusalimschy, *Revisiting Coroutines* (2009) | fiber, green thread |
| reactor | Event demultiplexer dispatching I/O readiness/completion to handlers | Schmidt, *Reactor* pattern (1995) | event loop (acceptable in prose) |
| future | Placeholder for a value produced by a concurrent computation | Baker & Hewitt (1977); Friedman & Wise (1976) | promise, task |
| fork | Start a concurrent computation, returning a future | Conway (1963) | spawn, go, launch |
| spawn | Start an operating-system process (`reactor.spawn`); never a coroutine, which is a `fork` | POSIX `posix_spawn`; ADR 0023 | spawn for a coroutine |
| join | Wait for one or several futures | Conway (1963) | await all, gather, Promise.all |
| select | Wait for the first of several alternatives to become ready | Hoare, CSP (1978); Dijkstra, guarded commands (1975) | race, any |
| deadline | Absolute bound on the completion of a computation. `reactor.deadline` accepts a deadline as an instant (`reactor.at`) or as a relative duration | — | timeout, for an instant |
| timeout | Relative duration in seconds that bounds an operation. An option or argument that takes only a duration is named `…_timeout` (`handshake_timeout`), never `…_deadline` | — | deadline, for a duration |
| stream | Ordered sequence of bytes read, written and closed in order, over a file, a connection or another stream | Ritchie, *A Stream Input-Output System* (1984) | socket (for transports that are not sockets), channel (a channel carries values between coroutines) |
| back-pressure | A producer suspends while its consumer is slower, instead of buffering without bound | *Reactive Streams* specification (2015) | throttling, rate limiting |
| half-close | Ending one direction of a connection while the other stays usable (`shutdown`) | RFC 9293, section 3.6 | — |
| primary | The process that starts, supervises and, for some strategies, feeds the workers (in `test.run_parallel`, the process that runs the test files in workers and replays their events) | Buschmann et al., *Pattern-Oriented Software Architecture* vol. 1 (1996), Master-Slave pattern | master, coordinator, parent (for the operating-system relation, "parent process" is accepted) |
| worker | A process with its own reactor that does the work the primary hands to it (it serves requests; in `test.run_parallel` it runs one test file); workers share nothing | Buschmann et al. (1996), Master-Slave pattern | slave, child process (for the operating-system relation) |
| message pipe | A framed connection between two processes that carries string messages and, optionally, a stream handle (`reactor.ipc`). Not to be confused with `PipeStream`, a local stream socket (Unix-domain socket, named pipe on Windows) | POSIX `pipe(2)`; ADR 0023 | channel (reserved for communication between coroutines) |
| hand-over | The primary passes an accepted connection to a worker through the message pipe (`round_robin` listening strategy; `hand_over`, `HandOverTarget`, `HandOverListener`) | ADR 0023 | dispatch, pass, forward |
| peer | The remote end of a connection (`peer_address`) or of a message pipe (`Peer`) | RFC 9293 | remote (in "remote address"), client (when the role is unknown) |
| listening strategy | How the workers obtain connections: `reuseport` or `round_robin` ([ADR 0023](adr/0023-multi-process-serving.md)) | — | cluster mode |
| computation | A running unit of the scheduler: a coroutine started by `fork` or `detach`, or the main coroutine; what a scope owns and a future stands for | `concurrency.md` | task |
| suspension point (suspend) | A call at which the running coroutine yields to the reactor: every I/O operation and every waiting primitive of `hecate.reactor` (`join`, `select`, `sleep`, `scope`, `deadline`, channel and lock operations; `fork`, `detach`, `with_ambient` and `ambient` only require a managed coroutine). A suspended call does not block the reactor | `concurrency.md` | blocking, async |
| cancellation | Cooperative request to stop a computation | — | abort, kill |
| scope | Structured-concurrency region owning forked computations | Sústrik (2016); Smith, *nursery* (2018) | task group, nursery |
| ambient context | The immutable key-value bindings visible to a running computation and inherited, as they are at the moment of the call, by the computations it forks or detaches (`reactor.with_ambient`, `reactor.ambient`). An exception to explicit passing, for cross-cutting values | [ADR 0025](adr/0025-ambient-context.md); Swift task-local values; Java `ScopedValue` | thread-local, context variable, MDC |
| ambient binding | One key bound to one value while a call to `with_ambient` runs; it shadows an outer binding of the same key and disappears when the call returns or raises | ADR 0025 | — |
| ambient key | The identity of a binding: any non-nil value, a module-private table by convention, so that two packages cannot collide | ADR 0025 | — |
| logger context | The fields a `Logger` adds to every record (`context` option, `with_context`); it wins over the ambient context | `logging.md` | MDC |
| bound log fields | The fields bound by `log.bind` in the ambient context, which the default `context_provider` of a logger reads | `logging.md`; ADR 0025 | — |
| request context | The values bound in the ambient context around the serving of one request: the request id (`kernel`, with `log.bind`), possibly the principal (`security`) and a deadline budget; planned, not implemented | ADR 0025 | — |
| channel | Communication of values between coroutines | Hoare, CSP (1978) | queue (when used for communication) |
| semaphore | Counting synchronisation primitive | Dijkstra (1965) | limiter |
| mutex | Mutual exclusion lock | Dijkstra (1965) | lock (acceptable in prose) |
| monitor | Mutex with condition variables | Hoare (1974); Brinch Hansen (1973) | — |
| condition | Condition variable attached to a monitor | Hoare (1974) | event, signal |

## Object model and architecture

| Term | Meaning | Reference | Instead of |
|---|---|---|---|
| class | Template for objects with shared behaviour | — | — |
| trait | Reusable set of methods composed into a class with explicit conflict resolution | Schärli, Ducasse, Nierstrasz, Black (2003) | mixin (unless linearised mixins are meant), concern |
| interface | Set of required method signatures, checked for conformance | — | protocol (acceptable), contract (reserved for API contracts) |
| finalisation | Step that resolves trait composition and interface conformance, then flattens members into the class table | Schärli et al. (2003) | build, seal, compile |
| conformance | A class provides every method an interface requires | — | compliance |
| superclass | Class from which a class inherits (single inheritance) | — | parent class, base class |
| enumeration | Closed named set of values | — | enum |
| cause chain | Errors linked by `cause`, rendered by `__tostring` | — | — |
| precondition | What the caller of an operation must ensure: valid arguments and an object in a state that allows the operation. A broken one is a programmer error and raises a `PreconditionError`: an `ArgumentError` for a wrong argument, a `StateError` for an object in the wrong state (closed, already serving, not prepared) | Meyer, *Object-Oriented Software Construction* (1988), Design by Contract; OQ-77 | illegal state, invalid operation (for a state error) |
| inversion of control | The framework calls user code | Fowler (2004) | — |
| container | Object that resolves and constructs dependencies | Fowler (2004) | service locator (an anti-pattern, not a synonym) |
| service | An object registered in the container and resolved by it | Fowler (2004) | bean, provider |
| service scope | The region in which a `scoped` service has one instance (`Container:open_scope`); the kernel opens one per request as `request.services`. Not a reactor scope | `container.md` ("Lifetimes"); OQ-105 | request scope, scope (alone, which names the structured-concurrency region) |
| action | The function that serves a request: a controller method, a route function, or the function given to `http.Server`; what filters wrap. "Handler" is reserved for I/O completion handlers of the reactor | `http-and-routing.md` | handler |
| controller, route module, feature module | The two route declaration styles (a class of actions, or `hecate.routes(name)`) and the kernel's grouping of them into a feature module ([ADR 0006](adr/0006-declarative-routes-as-runtime-data.md)) | ADR 0006; `http-and-routing.md` | router group, blueprint, plugin; "module" alone, which is ambiguous with a Lua module |
| chain of responsibility | Ordered handlers around an action | Gamma et al. (1994) | middleware stack |
| filter | One element of the chain around an action | — | middleware |
| composition root | Single place where the object graph is assembled | Seemann (2011) | bootstrap file |
| entity | A class whose instances have an identity and are persisted by a data mapper | Evans (2003) | model, record |
| value object | Immutable object compared by value | Evans (2003) | DTO (when immutability is meant) |
| representation | The transferable form of a resource state | Fielding (2000); RFC 9110 | DTO, view model |

## Data

| Term | Meaning | Reference | Instead of |
|---|---|---|---|
| relation | Set of tuples over a heading of attributes | Codd (1970) | table (in the ORM API; "table" stays correct for SQL DDL) |
| tuple | Element of a relation | Codd (1970) | row, record |
| attribute | Named, typed component of a heading | Codd (1970) | column, field (in mapping metadata) |
| predicate | Boolean condition over tuples | Codd (1970) | where clause |
| projection (π) | Restriction to a subset of attributes | Codd (1970) | select columns |
| selection / restriction (σ) | Restriction to tuples satisfying a predicate | Codd (1970) | where / filter |
| join (⋈) | Combination of relations on a predicate | Codd (1970) | — |
| derived table | A query made a relation by giving it an alias, `relation(query, { alias })`; its attributes keep the names the query gives and are qualified by the alias | ISO/IEC 9075-2 (derived table); Codd (1970), rename | inline view, subquery in `FROM` |
| common table | A named query, defined apart from its use, that another query reads as a relation (`common_table`, `with`); a recursive one declares its attribute names and `query` never evaluates it | ISO/IEC 9075-2 (with clause) | CTE (as a name; "common table expression" is the SQL term) |
| aggregate | A value computed over the tuples of a group, or of the whole input without grouping (`count`, `sum`, `average`, `minimum`, `maximum`); it is refused in a selection, a join condition and a grouping key | ISO/IEC 9075-2 (set function) | aggregation function, aggregate function |
| sub-query | A query used as a value or as a predicate inside another query (`scalar`, `exists`, `in_query`); it may read the attributes of the query around it | ISO/IEC 9075-2 (subquery) | nested select, inner query |
| bound parameter | A literal that a statement carries apart from its text: a `parameter` node that a translator binds, in the order it documents, and that the driver sends, never written into the text and never escaped | ISO/IEC 9075-2 (dynamic parameter) | interpolated value; placeholder (for the mark in the text) |
| constant | The literal of a database-schema definition (a default, a check): a definition binds nothing, so `query` validates the value and the translator writes it inline, escaped | ISO/IEC 9075-2 (default clause, check constraint) | literal, bound value (in a definition) |
| statement | A node that changes the data (`insert`, `update`, `delete`) or the database schema (a definition); it is not a query, so no operator, join, sub-query or common table accepts it, and `statement:check()` refuses it while it is incomplete | ISO/IEC 9075-2 | command; query (for a statement that changes data) |
| evaluator | What turns a tree into something runnable (`hecate.query.Evaluator`): an SQL translator, later one over lists; it names itself, reports its `capabilities()`, says what it `supports` and `compile`s a tree into a plan | [ADR 0036](adr/0036-query-evaluators.md) | engine, driver; "translator" stays correct for the SQL evaluators |
| plan | The immutable result of `compile`: the bound values in the order in which the evaluator binds them and what the evaluator needs to run them (for SQL, the text; over lists, a closure pipeline); compiled once, run many times | [ADR 0036](adr/0036-query-evaluators.md) | prepared statement (in general), query (for the result) |
| data mapper | Moves data between objects and a database, keeping them independent | Fowler, *PoEAA* (2002) | — |
| unit of work | Tracks changes during a business transaction and commits them atomically | Fowler, *PoEAA* (2002) | session (a session of `security` is something else), entity manager |
| identity map | Ensures each tuple is loaded once per unit of work | Fowler, *PoEAA* (2002) | cache |
| repository | Collection-like access to aggregates | Evans (2003); Fowler (2002) | DAO |
| database schema | The relations, constraints and indexes of a database (SQL DDL); not a `hecate.schema` type declaration | ISO/IEC 9075 | schema (alone, in data access) |
| migration | Versioned, reversible transformation of the database schema | — | — |
| connection pool | Bounded set of reusable connections | — | — |

### Relational algebra and SQL

| Relational algebra (Hecate API) | SQL |
|---|---|
| `projection` | `SELECT a, b` |
| `selection` (also `restriction`) | `WHERE ...` |
| `join` (⋈) | `JOIN ... ON ...` |
| `rename` (ρ) | `AS` |
| `union`, `intersection`, `difference` | `UNION`, `INTERSECT`, `EXCEPT` |
| `grouping` (γ), `having` | `GROUP BY`, `HAVING` |

This table appears at the top of the `query` and `orm` reference pages.

## Security

| Term | Meaning | Reference | Instead of |
|---|---|---|---|
| authentication | Establishing which party a request comes from | RFC 9110, section 11 | login (as a noun for the mechanism) |
| authorisation | Deciding whether that party may do what it asks | NIST SP 800-162 | permission check, guard |
| principal | The identity a request was authenticated as | — | user, identity object |
| scope | A named permission granted to a principal | RFC 6749, section 3.3 | — |
| claim | A statement about a principal, as a token carries it | RFC 7519 | — |
| policy | A function of the principal and the request that grants or refuses | NIST SP 800-162 | rule, voter, guard |
| session | State the server keeps for a principal between requests, named by a cookie | OWASP ASVS V7 | — |

## Types and validation

| Term | Meaning | Reference | Instead of |
|---|---|---|---|
| refinement type | A base type restricted by predicates (`integer` with `minimum = 1`) | Freeman & Pfenning (1991) | constrained type, validator |
| sum type / tagged union | Value that is exactly one of several variants | — | discriminated union (acceptable, OpenAPI term) |
| product type | Record of named components | — | — |
| coercion | Conversion of a textual input to a typed value | — | casting, parsing (when coercion is meant) |
| schema | Declaration of a type usable for validation, coercion and contract emission | JSON Schema 2020-12 | model, DTO |
| violation | One reason a value does not conform to a schema, with its JSON Pointer path, a code and a message; `validate` collects them all | RFC 6901 | error (for one reason), failure |
| class-bound schema | The schema of a class, returned by its class-level `schema()` and named by `schema.of(Class)`; the class owns the schema name, and `build` makes an instance of it | [ADR 0006](adr/0006-declarative-routes-as-runtime-data.md); OQ-50 | model, DTO |
| presence set | The names of the attributes that were present in the content from which an instance was built, explicit `null` included (`schema.sent`); it tells unchanged from cleared in a PATCH | OQ-50, OQ-90 | dirty flags, `json.null` as an attribute value |
| work budget | The fixed number of steps one `validate`, `coerce` or `build` call may spend before it ends with a `complexity_limit` violation | OQ-91 | timeout, for a count of steps |
| validator | The compiled check of a schema, a closure made at declaration that appends violations; internal, never the name of a type or of a public object | package invariant of `schema` | a synonym of refinement type or schema |
| build | `Schema:build`: validate decoded content, then make the instance of each class-bound part (without calling `init`) | OQ-50, OQ-90 | construct, hydrate, deserialise |
| Representable | Interface of a class whose instances have a representation, declared once by the class-level `schema()` that the interface requires (`schema.Representable`); `schema.of` refuses a class that does not declare it | Fielding (2000); RFC 9110 | DTO, view model |
| represent | `Schema:represent`: convert an instance to the plain values of its representation, to be encoded as JSON | OQ-95; RFC 9110 | serialise |
| fail-fast mode | The mode in which a validator stops at its first violation and builds no detail; a `union` uses it to decide its alternatives | OQ-91 | short-circuit mode |
| minor units | The smallest unit of a currency (cents), held in an integer instead of a decimal fraction | ISO 4217 | decimals, for money |
| union (sum type) | The `union` constructor of `schema` is a sum type (`anyOf`); it is not the relational `UNION` of the query builder (see the SQL table above), and the context says which is meant | JSON Schema 2020-12 section 10.2.1.2 | — |

Schema keywords follow JSON Schema 2020-12 vocabulary in `snake_case`: `minimum`,
`maximum`, `exclusive_minimum`, `multiple_of`, `min_length`, `max_length`, `pattern`,
`format`, `min_items`, `max_items`, `unique_items`, `enum`, `const`.

## HTTP

Terms from RFC 9110 are used as defined: *resource*, *representation*, *method*,
*status code*, *field* (header field), *content* (message body), *media type*.
Errors are *problem details* (RFC 9457; `hecate.problem.*` is the namespace). Path parameters follow URI Template syntax
(RFC 6570, level 1 subset).

| Term | Meaning | Source | Instead of |
|---|---|---|---|
| origin | The scheme, host and port of a URL: the key of the client's connection pool and the unit of the same-origin rule for redirects | RFC 6454; RFC 9110 section 4.3.1 | site, domain |
| head | The start line and the fields of a message, up to and including the empty line (a request head, a response head) | RFC 9112 section 2.1 ("message head") | header (the word names a single field only in prose about fields), preamble |
| persistent connection | A connection kept open for several messages (keep-alive) | RFC 9112 section 9.3 | keep-alive connection (acceptable in prose) |
| pipelining | Several requests sent on a connection without waiting for the responses, answered in request order | RFC 9112 section 9.3.2 | batching |
| lease | The right to use one connection of a pool for one exchange, held until its response content is read or closed | Gray and Cheriton (1989) | ticket, checkout token |
| path template | A route's path with parameters: literal segments, parameters `{id}` (a whole segment, or one expression with literal text around it) and a last-segment wildcard `{path...}`; a subset of RFC 6570 level 1 | RFC 6570 section 1.2 | route pattern, URL pattern |
| route table | The list of route declarations a router compiles at boot, and that introspection gives back | [ADR 0006](adr/0006-declarative-routes-as-runtime-data.md) | routing table, URL map |
| dot segment | A path segment `.` or `..`, resolved before routing | RFC 3986 section 3.3, section 5.2.4 | relative segment |
| grace period | The time `Server:shutdown` lets requests in flight finish before cancelling them | [ADR 0023](adr/0023-multi-process-serving.md) | drain timeout (that is the unread-content drain of a response) |

## Configuration

| Term | Meaning | Reference | Instead of |
|---|---|---|---|
| configuration | The immutable, validated key-value tree a process is booted with, merged from layers (`hecate.config`); its accessor `secrets()` returns the dotted paths of its secret keys, sorted | `configuration.md`; The Twelve-Factor App, factor III | settings, options (an `options` table is an argument of a call) |
| configuration layer | One source of the merge, in increasing precedence: schema defaults, `config/default.lua`, `config/<environment>.lua`, environment variables, secret files | `configuration.md` | profile (for a layer), override |
| environment | The name of the deployment profile (`development`, `test`, `production`) that selects `config/<environment>.lua` (default `production`) | `configuration.md`; factor III | stage, mode |
| secret file | A file that holds the value of one secret key, as a container platform mounts it | `configuration.md` | key file |
| environment variable | A named text value of the process environment (`HECATE_DATABASE__PORT`); layer 4 of the configuration, its name derived from the path of a leaf; `<PREFIX>_ENV` names the environment | `configuration.md`; factor III | env var, flag |
| leaf | A declared key that is not an `object`: a scalar, an enumeration or an array; the unit that an environment variable or a secret file can supply | `configuration.md` | setting, option |
| `Section`, `List` | The frozen values of a configuration: a `Section` holds an object or a map, a `List` an array (also when empty); a write raises `ConformanceError` | `configuration.md` | table, dict, map (for the frozen object) |
| secret object | The wrapper of the value of a secret key (`hecate.log.Secret`, else `hecate.config.Secret`): `tostring` gives `[redacted]` and `reveal()` gives the value | `configuration.md` | masked value, sensitive string |
| framework keys | The keys that every configuration declares, `logging.*`, `limits.max_depth`, `errors.expose_details`, `requests.inputs`, `server.*` and `cors.*`, which an application cannot redeclare | `configuration.md` | built-in settings, core options |
| manifest | The file `hecate.project.lua` of a project: its name, version, Lua line, dependencies, development dependencies and the `doc`, `contract`, `test` and `scripts` sections | `cli-and-packaging.md` | project file, config file |
| project template | The set of files `hecate new` writes for a kind of project (`minimal`, `api`) | `cli-and-packaging.md` | skeleton, scaffold, boilerplate |
| project script | A command declared in the `scripts` of the manifest, or a Lua file inside the project, that `hecate run` runs in the project environment | `cli-and-packaging.md` | task |
| setting | Not used: say configuration (the whole tree), key (one entry) or option (an argument of a function or a command); a name that a product gives its own thing keeps it (`.vscode/settings.json`) | rule 4 | setting(s) |

## Documentation

| Term | Meaning | Reference | Instead of |
|---|---|---|---|
| audience | The kind of reader a documentation site is written for: `user` or `maintainer`. Each audience is a content tree of its own, `<guides_dir>/<audience>/`, built into its own documentation site; a page has no audience key, its audience is the tree it lies in. A second axis next to the Diátaxis type, which sorts pages by what they do for the reader | `documentation.md`; Diátaxis | persona, role, level |
| user documentation | The pages for the `user` audience: how to build, run and operate an application on the public API, with the concepts and the public extension points that help. "User" here is the reader of the application's documentation, distinct from the person who writes a Hecate project (who is a maintainer of that project) | `documentation.md`; OQ-144 | end-user documentation, public documentation |
| maintainer documentation | The pages for the `maintainer` audience: how to change Hecate or the project itself (architecture, ADRs, internals, CI and release, the reference of `*.internal` modules) | `documentation.md`; OQ-144 | internal documentation, developer documentation, contributor docs |
| guide | A hand-written Markdown page of a content tree (`<guides_dir>/<audience>/<locale>/*.md`), as opposed to a generated page. Its origin is meant, not its Diátaxis type (tutorial, how-to, explanation, reference) | `documentation.md` | doc page (for a hand-written page), manual |
| documentation site | The static site that `hecate.doc` builds from one audience tree (`<guides_dir>/<audience>/`) into its own directory, `<out>/<audience>/`: two audiences are two documentation sites, never one site with two parts. "Site" here is never an origin, which is the scheme, host and port of a URL | `documentation.md` | docs site, website (the website is `website/`, the documentation site of the framework), portal |
| generated page | A page that `hecate.doc` writes into the content tree and marks as generated (`generated: true`, a header comment); it is never edited by hand and is replaced at each build | `documentation.md` | auto-generated doc, stub |
| licences page | The generated page `third-party-licences.md` that lists the rocks of an installed tree with their licences and what the site bundles (`licences_page`) | `documentation.md` | credits page, NOTICE page, attributions |
| time complexity, space complexity | The asymptotic number of steps, and of memory, that a function needs as a function of quantities the caller can see (arguments, results); stated in the complexity block of its documentation, worst case unless qualified `amortised` or `expected`; the work of an external system and the body of a callback are not counted | Cormen, Leiserson, Rivest and Stein, *Introduction to Algorithms*, chapters 3 and 17; [ADR 0035](adr/0035-complexity-annotation.md) | speed, performance (for a bound) |
| code reference | The reference of Lua modules, classes and functions generated from LuaLS annotations (`reference/<package_name>/`); it documents Lua code and no HTTP route | `documentation.md`; ADR 0012 | API docs, API reference |
| API reference | Reserved for the reference of the HTTP API, which is the OpenAPI contract: `hecate.doc` does not produce one (the contract is served by `openapi` and a viewer is the user's own wiring) | OpenAPI 3.1; ADR 0012 (amended 2026-11-19), ADR 0022 | code reference (for Lua code) |

## Logging

Severities follow RFC 5424: `emergency`, `alert`, `critical`, `error`, `warning`,
`notice`, `informational`, `debug`.
A *severity* is the urgency of a record; a logger records the severities at least as urgent as its own
`severity` option (never "level" or "threshold").

A *named severity* is an entry of `logging.severities`: the severity of the logger whose `name` is that key, matched exactly
(`configuration.md`; never "per-logger level").

## Testing

xUnit terms (ADR 0008, `docs/architecture/testing.md`) and the terms of property-based testing.

| Term | Meaning | Reference | Instead of |
|---|---|---|---|
| test case | A class whose `test_*` methods are tests (`test.Case`) | Meszaros, *xUnit Test Patterns* (2007) | test class, spec |
| test suite | The cases loaded from one test file; the unit of reporting (`suite_started`) | Meszaros (2007) | test group |
| fixture | The state a test sets up before it runs; in `test.boot`, the container overrides of a booted application | Meszaros (2007) | context, scenario |
| fake | A working substitute of a service, bound over the real one in a test (a test double) | Meszaros (2007) | mock, stub, spy |
| assertion | A check a test makes; a failed one raises `AssertionFailure` | Meszaros (2007) | expectation, matcher |
| lifecycle methods | `set_up`, `tear_down`, `set_up_case` and `tear_down_case` of a test case | Meszaros (2007) | hooks, before and after |
| runner | Executes test cases, each test in its own reactor, and reports events | Meszaros (2007) | test harness |
| reporter | Consumes the events of a run: console, TAP, JUnit XML or JSON lines | Meszaros (2007) | formatter, listener |
| property | A predicate that must hold for every value a generator produces | Claessen and Hughes, QuickCheck (2000) | invariant test, fuzz test |
| generator | A seeded source of values valid for a schema (`test.Generator`) | QuickCheck (2000) | factory, faker |
| seed | The integer that fixes the sequence of a generator | QuickCheck (2000) | random state |
| counterexample | A value for which a property fails | QuickCheck (2000) | failing input |
| shrinking | Reducing a counterexample to a smaller one that still fails | QuickCheck (2000) | minimisation, reduction |
| line coverage | The lines of the sources that ran during a run (`test.LineCoverage`, LCOV) | none | code coverage (accepted in prose) |
