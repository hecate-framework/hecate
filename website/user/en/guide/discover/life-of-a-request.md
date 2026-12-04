---
description: What happens to an HTTP request in hecate, from the connection read by the reactor to the response written - filters, routing, validation, the action and serialisation.
order: 3
---

# The life of a request

*What does hecate do between a request arriving and an answer leaving?*

A request is a message from a client: a method (`GET`, `POST`), a path (`/books/7`), header fields and sometimes
content. The answer is a message back. Between the two, hecate reads, finds the right code, checks the input, runs
your action and writes the result. This page follows one request through those stages. It uses the words
[key concepts](key-concepts.md) introduced: filter, route, schema, action.

```mermaid
flowchart TD
    A["Request read"] --> B["Global filters"]
    B --> C{"Route<br/>found?"}
    C -- no --> E["404 / 405 / 400<br/>problem"]
    C -- yes --> D["Route filters"]
    D --> V{"Input<br/>valid?"}
    V -- no --> U["422 problem"]
    V -- yes --> X["Your action"]
    X --> R["Response written"]
    E --> R
    U --> R
```

The picture shows the three ways out: a problem because no route matches, a problem because the input is wrong, or
your action. All three end the same way, with a response written. The numbered steps below give the exact order,
including the parts the picture leaves out. How the packages are layered is explained in [Architecture and layers](../../../../../maintainer/en/explanation/architecture-and-layers/), on the maintainer site.

1. The reactor reports that a connection is readable. `http.Server` parses the request head with llhttp.
2. The server runs the action of the application in a new [coroutine](../../reference/glossary.md#concurrency), inside
   a [scope](../../reference/glossary.md#concurrency) of its own for this request.
3. The global [filters](../../reference/glossary.md#object-model-and-architecture) of the application run.
4. Inside them, the guard catches errors, and the router matches the method and the path. A request that matches
   nothing gets a `404`, `405` or `400` problem response, which flows back through the global filters.
5. The filters of the feature module, of the controller and of the route run.
6. The kernel coerces and validates the path parameters, query, header fields, cookies and content against the
   schemas of the route. A failure is a `422` problem response.
7. The [action](../../reference/glossary.md#object-model-and-architecture) runs: a controller method or a function. It
   returns a value, a `Response` or a problem.
8. The kernel serialises the result into a
   [representation](../../reference/glossary.md#object-model-and-architecture), validating it against the response
   schema in development and test.
9. The server writes the response. Writing suspends until the bytes are handed to the system.

The inputs are validated after the filters, just before the action: a filter that refuses a request (authentication,
for example) costs no read of its content. The request scope does not end before every computation forked while
serving the request has ended, so background work cannot outlive its request unnoticed.

## Going further

- [Schemas and contracts](schemas-and-contracts.md): the schemas of step 6, and why they are values the framework can
  read.
- [Filters](../handle-real-traffic/filters.md): the chain of steps 3 and 5, with authentication and CORS written as
  filters.
- [Map domain errors to problem details](../make-it-serious/map-domain-errors-to-problem-details.md): how the
  problems of steps 4 and 6 are built, and how to declare your own.
- [The concurrency model](../concurrency-and-processes/concurrency-model.md): why step 2 gives each request its own
  coroutine and scope.
