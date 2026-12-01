---
title: How-to guides
description: Recipes that solve one problem with hecate, each written for hecate 0.x and Lua 5.5.
hecate: "0.x"
lua: "5.5"
order: 0
---

# How-to guides

Each guide solves one problem and assumes you know the basics. For the reasons behind a recipe,
read the matching page of the [explanation](../explanation/index.md) section.

## Projects and delivery

- [Install hecate](install-hecate.md): the release archives and their checksums, the Linux packages (deb, rpm, Arch,
  Alpine), the Windows zip and the macOS archive.
- [Create and run a project](create-and-run-a-project.md): `hecate new`, `install`, `test`, `serve`, the contract, the
  documentation and the dependencies, with the `hecate` command.
- [Deliver to a server](deliver-to-a-server.md): a release archive, a systemd unit, versions behind a symbolic link
  and a reverse proxy, without Docker.

## Network and processes

- [Connect and serve over TCP](connect-and-serve-over-tcp.md): connect, accept connections,
  read and write lines, half-close, resolve names.
- [TLS client and server](tls-client-and-server.md): trust the system store or a private
  authority, serve TLS, require client certificates, read TLS errors.
- [Deadlines and cancellation on streams](deadlines-and-cancellation.md): bound a connect, a read
  or an accept, and know what a cancelled operation leaves behind.
- [UDP, Unix sockets, named pipes and DNS](udp-pipes-and-dns.md): the transports other than TCP.
- [Run child processes and pass connections between processes](run-processes-and-pass-connections.md):
  `run_process`, `spawn`, the message pipe and handing a connection to a child.
- [Offload CPU-bound work to the thread pool](offload-cpu-bound-work.md): `reactor.offload`, self-contained
  functions, the values that cross, errors, cancellation and the pool size.
- [Concurrency](concurrency.md): fork and join, scopes, select, deadlines, channels, and a mutex for shared state.

## Application

- [Configure an application](configure-an-application.md): layers, environment variables, secrets, validation at boot,
  the logging and depth keys.
- [Map domain errors to problem details](map-domain-errors-to-problem-details.md): built-in problem classes,
  your own with `problem.define`, returned or raised, the guard and `errors.expose_details`.
- [Build an application with feature modules](build-an-application.md): controllers and route modules grouped in modules, `hecate.respond`, problems, boot.
- [Filters](filters.md): the four layers of the chain and their order, authentication and CORS written as filters.
- [Multi-process deployment, graceful shutdown and health checks](multi-process-deployment.md): workers, strategies,
  signals, the grace period, the rolling reload and a health route.
- [Run an application with Docker Compose](run-with-docker-compose.md): a Compose file for development (build image,
  reload) and one for production (runtime image, read-only, no compiler).
- [Render the contract with Docker Compose](render-the-contract-with-docker-compose.md): the application in the
  published runtime image and a pinned Swagger UI, joined by CORS.
- [Before going to production](before-going-to-production.md): a checklist of the environment, error details, logging
  and redaction, secrets, the access log, listening and limits, workers and shutdown.

## HTTP

- [Serve HTTP](serve-http.md): start a server, write an action, answer with JSON and problem
  details, set cookies, shut down.
- [Stream HTTP content](stream-http-content.md): read request content chunk by chunk and stream
  a response.
- [Use the HTTP client](use-the-http-client.md): requests, pooled connections, redirects,
  deadlines and failures.
- [Handle forms and multipart](handle-forms-and-multipart.md): urlencoded forms, uploads and
  untrusted filenames.
- [Set limits, timeouts and TLS on the HTTP server](http-limits-timeouts-and-tls.md): every
  bound, its default, and HTTPS.
- [Route requests](route-requests.md): path templates, precedence, 404 and 405 with `Allow`,
  percent-decoding and dot segments, reverse routing.
- [Validate values with schemas](validate-with-schemas.md): declare schemas, collect violations with
  JSON Pointer paths, emit JSON Schema.

## Application structure

- [Use the container](use-the-container.md): bind services, choose lifetimes, validate the graph at boot,
  resolve by constructor injection, close services and replace them in tests.

- [Test an application](test-an-application.md): test cases, booting the application with fakes, the in-process client,
  route coverage, generated values and properties with shrinking.

- [Serve and export the contract](serve-and-export-the-contract.md): the `openapi` option, the served document, export
  as JSON, lint and breaking-change diff.

## Performance

- [Measure performance](../../../maintainer/en/how-to/measure-performance/): run the TCP echo benchmark, read its figures and
  compare a change with its base.

## Data

- [Encode and decode JSON](encode-and-decode-json.md): integers and floats, `null`, empty
  arrays, canonical output and decode errors.
- [Normalise Unicode strings](normalise-unicode-strings.md): compare names in Normalization Form C, decompose,
  read the errors, know and change the Unicode version.
- [Log structured records](log-structured-records.md): severities, context, sinks, secrets and
  volume limits.
