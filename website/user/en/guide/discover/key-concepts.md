---
description: The key ideas of hecate, each with a picture - the contract, the path of a request, concurrency that reads like sequential code, errors as problem details, configuration, modules and the container, the object model and the layers of packages.
order: 2
---

# Key concepts

*What are the handful of ideas the rest of hecate is built on?*

This page is a map. Each section answers one question, shows one picture, explains the idea in plain words, and says
where to read more. Read it once after [What is hecate?](what-is-hecate.md), and come back to it whenever a later
page loses you.

```mermaid
flowchart TD
    A["1. The contract"] --> B["2. The path<br/>of a request"]
    B --> C["3. Concurrency"]
    B --> D["4. Errors"]
    B --> E["5. Configuration"]
    B --> F["6. Modules and<br/>the container"]
    F --> G["7. The object model"]
    G --> H["8. The packages"]
```

## 1. The contract

*How can one declaration drive so many things?*

```mermaid
flowchart TD
    S["Schema<br/>(a Lua value)"] --> R["Route<br/>(a Lua table)"]
    R --> V["validate"]
    R --> O["OpenAPI<br/>document"]
    R --> M["route table<br/>(introspection)"]
```

A route is not hidden in a function or a comment. It is a Lua table: a method, a path, the
[schemas](../../reference/glossary.md#types-and-validation) of what comes in and what goes out, the problems it can
answer, and the [action](../../reference/glossary.md#object-model-and-architecture) that does the work. A schema is a
Lua value too, and it is immutable.

Because both are plain data, the framework can read them. At boot it compiles the routes into a router and each
schema into a fast check. For each request it validates the input against them. On demand it walks the same data to
produce the OpenAPI 3.1 document, the *contract*. The list of declared routes is called the
[route table](../../reference/glossary.md#http), and the application can give it back to you.

What the picture cannot say: the contract is not generated from comments or from a second file. It is computed from
exactly the values the server runs on, so the two cannot disagree.

**See more.** [Schemas and contracts](schemas-and-contracts.md) explains why a schema is a runtime value, how
validation, coercion and build differ, and the limits of the translation to JSON Schema.

## 2. The path of a request

*What does hecate do between a request arriving and an answer leaving?*

```mermaid
flowchart TD
    N["Connection<br/>read by the server"] --> F["Filters"]
    F --> T["Router<br/>finds the route"]
    T --> I["Validation<br/>of the inputs"]
    I --> X["Your action"]
    X --> O["Encoding<br/>of the answer"]
    O --> W["Response<br/>written"]
```

A client connects and sends a request. The server parses it. The [filters](../../reference/glossary.md#object-model-and-architecture)
run first: they are the layers around your action, where you put what concerns many routes, such as authentication.
Then the router finds the route that matches the method and the path. The inputs are coerced and validated against
the schemas of that route. Only then does your action run, with the checked data. What it returns is encoded as JSON
and written back.

What the picture cannot say: a request that matches no route, or fails validation, never reaches the action. It gets
an error answer, which flows back out through the filters like any other answer. And the inputs are validated after
the filters, so a filter that refuses a request (a missing credential) costs no reading of the body.

**See more.** [The life of a request](life-of-a-request.md) follows the same path step by step, with the exact order
of the filters and what the request scope guarantees.

## 3. Concurrency that reads like sequential code

*How can one process serve many clients at once?*

```mermaid
sequenceDiagram
    participant A as Request A
    participant R as Reactor
    participant B as Request B
    A->>R: read the database (suspend)
    R->>B: run
    B->>R: write a file (suspend)
    R->>A: the database answered (resume)
```

Waiting is the slow part of a service: for the network, for a disk, for a database. A process that stopped at every
wait would serve one client at a time.

hecate runs a [reactor](../../reference/glossary.md#concurrency) in each process. A reactor is a loop that watches
many waits at once and wakes whoever is ready. Each request runs in its own Lua
[coroutine](../../reference/glossary.md#concurrency), a function that can pause and be resumed later. When your code
calls an operation that has to wait, such as reading from a connection, the coroutine *suspends*: it pauses, the
reactor runs another request, and when the data has arrived the first coroutine continues where it stopped.

For you, this changes nothing in how the code reads:

```lua
local line = reader:read_line()
writer:write("echo: " .. line .. "\n")
```

The first line may suspend for a long time. It still looks like a normal call that returns a value. There is no
callback and no `await`. The functions that can suspend are an exact, documented list, the
[suspension points](../../reference/glossary.md#concurrency).

What the picture cannot say: suspension does not help code that computes for a long time without waiting. That code
holds the thread, and every other request waits. Heavy computation goes to another process, and several
[worker](../../reference/glossary.md#concurrency) processes use several cores. Concurrency is explicit only where you
ask for it: you start a concurrent computation with `fork` and wait for its future with `join`, inside a
[scope](../../reference/glossary.md#concurrency) that does not end before they do.

**See more.** [The concurrency model](../concurrency-and-processes/concurrency-model.md) lists every suspension
point, explains scopes, cancellation and what stays safe between suspensions, and shows how processes use the
cores.

## 4. Errors as problem details

*What does a client see when something goes wrong?*

```mermaid
flowchart TD
    E1["Wrong input"] --> P["Problem"]
    E2["Missing resource"] --> P
    E3["Bug in your code"] --> G["Generic 500"]
    P --> J["application/problem+json"]
    G --> J
```

An API that answers a mistake with a different shape on every route forces each client to learn each shape. The
standard [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457) fixes this: an error is a JSON object with the media type
`application/problem+json`, holding a `type` (a URI that names the kind of problem), a `title`, a `status` and a
`detail` for this occurrence. Extra members can add data, for example which fields were invalid.

In hecate a [problem](../../reference/glossary.md#http) is a class. You return an instance from an action, or raise
it from any depth of your code, and the framework turns it into that answer. The classes for common statuses exist
(`NotFound`, `Conflict`, `UnprocessableContent`), and you declare your own for the errors of your domain. The
problems a route can answer are part of its declaration, so they are in the contract too.

What the picture cannot say: an error that is *not* a problem, a bug or a failed database call, never leaks. The
client gets a generic `500` that names nothing, and the real error goes to the log. The configuration key
`errors.expose_details` is how a development setup chooses to show more.

**See more.** [Map domain errors to problem details](../make-it-serious/map-domain-errors-to-problem-details.md)
shows how to declare your own problems and how a domain error becomes an answer.

## 5. Configuration in layers

*How does one application run on my laptop, in tests and in production?*

```mermaid
flowchart TD
    L1["1. Defaults<br/>(in the schema)"] --> L2["2. config/default.lua"]
    L2 --> L3["3. config/ENV.lua"]
    L3 --> L4["4. Environment<br/>variables"]
    L4 --> L5["5. Secret files"]
    L5 --> C["Configuration<br/>(immutable)"]
```

The [configuration](../../reference/glossary.md#configuration) of a process is one tree of values: a port, a
database address, a logging severity. hecate builds it from five
[layers](../../reference/glossary.md#configuration). Each later layer overrides the earlier ones. The schema gives
defaults. `config/default.lua` holds the values every environment shares. `config/<environment>.lua` holds those of
`development`, `test` or `production`. Environment variables, such as `HECATE_DATABASE__PORT`, adjust a value for one
deployment without a file change. Secret files supply values that must not live in a repository or in the
environment, the way a container platform mounts them.

Configuration is declared with a schema, like everything else. At boot, hecate validates the result: an application
with a missing or invalid value does not start, instead of failing on the first request that needs it. The result is
immutable, and a secret prints as `[redacted]`.

What the picture cannot say: the environment name decides which file is layer 3. It is `production` unless you set it,
so a forgotten setting leads to the safest choice.

**See more.** [Configure an application](../make-it-serious/configure-an-application.md) declares the keys of an
application and shows each layer at work.

## 6. Modules, controllers and the container

*How do I organise an application that grows past one file?*

```mermaid
flowchart TD
    APP["Application"] --> M1["Feature module<br/>books"]
    APP --> M2["Feature module<br/>authors"]
    M1 --> C1["Controller<br/>(a class)"]
    M2 --> C2["Route module<br/>(functions)"]
    C1 --> S["Services<br/>(from the container)"]
    C2 --> S
```

There are two ways to declare routes. A [controller](../../reference/glossary.md#object-model-and-architecture) is a
class whose methods are the actions, for a feature with a state and dependencies. A route module, made with
`hecate.routes(name)`, is a list of routes whose actions are plain functions, for a small service. Both produce the
same route data. A *feature module* is the unit that groups the routes of one feature, for example everything about
books, and an `Application` is a list of them.

Your actions need things: a database connection, a clock, a mailer. The
[container](../../reference/glossary.md#object-model-and-architecture) builds and hands them over. You declare each
[service](../../reference/glossary.md#object-model-and-architecture) with the services it requires, and a lifetime:
one instance for the whole process, one per request, or a new one each time. The container checks the whole graph at
boot, so a missing service is an error before the first request, and a test can replace one with a fake.

What the picture cannot say: the container is not a global you reach into from anywhere. The framework builds your
controller with what it needs, so your code receives its dependencies instead of looking for them. This is called
inversion of control.

**See more.** [Build an application](../make-it-serious/build-an-application.md) groups routes into feature modules.
[Use the container](../handle-real-traffic/use-the-container.md) covers lifetimes, injection and fakes in tests.

## 7. The object model in one paragraph

*Why do all the packages feel the same?*

```mermaid
flowchart TD
    CL["Class"] --> SU["Superclass<br/>(single inheritance)"]
    CL --> TR["Traits<br/>(reused methods)"]
    CL --> IF["Interfaces<br/>(required methods)"]
```

Every package builds its objects with the same small system in `hecate.core`. A class has one superclass. Behaviour
that several classes share comes from traits, sets of methods that are composed into a class, and a conflict between
two traits must be resolved by name. An interface lists the methods a class must have. After you declare a class, you
*finalise* it: that step resolves the traits and checks the interfaces, so a mismatch is an error at load time. The
errors are classes of the same system, and they carry a cause chain.

What the picture cannot say: the object model is the reason a controller, a problem and a schema-bound class look
alike. If you learn it once, every package becomes predictable.

**See more.** [The object model](../down-to-the-network/object-model.md) explains single inheritance, traits,
interfaces, finalisation and the error hierarchy, and why hecate chose them.

## 8. The packages as layers

*What is the framework made of, and what depends on what?*

```mermaid
flowchart TD
    F["Framework<br/>kernel, config, container, openapi"]
    P["Protocol<br/>http, router, schema"]
    R["Runtime<br/>reactor, net, json, log"]
    O["Foundation<br/>core"]
    F --> P --> R --> O
```

hecate is a set of packages in layers. A package depends only on packages of a lower layer, and no package depends
on a package above it. The foundation holds the object model. The runtime holds the reactor, the network, JSON and
logging. The protocol layer speaks HTTP, routes and describes data. The framework layer ties them to your
application: the kernel is where the request path, the filters and the application live.

Two groups sit beside the layers. The data packages (SQL, drivers, mapper) and the tooling (the command line, the
test framework and the documentation generator) use the layers but are not part of the request path. The data
packages are not implemented yet.

What the picture cannot say: you rarely import these packages one by one. `require("hecate")` gives the surface an
application needs, and the individual modules are there when you want them.

**See more.** The [reference](../../reference/index.md) documents each package from its source. How the layering is
enforced is on the maintainer site, in
[Architecture and layers](../../../../../maintainer/en/explanation/architecture-and-layers/).

## Going further

- [The life of a request](life-of-a-request.md): the path of section 2, step by step, with the filter order.
- [Schemas and contracts](schemas-and-contracts.md): what a schema can say, and what it cannot yet translate.
- [Create your first project](../start/your-first-project.md): leave the theory and run a bookshelf API.
- [Anatomy of a project](../start/anatomy-of-a-project.md): where each concept above lives in the files.
- [Validate input with schemas](../make-it-serious/validate-with-schemas.md): your first real use of the contract.
- [The concurrency model](../concurrency-and-processes/concurrency-model.md): the rules behind section 3, when you
  need them.
