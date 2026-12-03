---
description: Why hecate serves requests with several processes that share nothing - one process uses one core, so a primary starts workers - how the workers get their connections (the two listening strategies), how the primary talks to them, and what exists today.
order: 5
---

# Multi-process serving

*My server uses one core of a machine that has eight. Why, and how does hecate use the others?*

This page is the explanation behind [Multi-process deployment](multi-process-deployment.md), which is the recipe. Read
it first if you wonder why the design is what it is. You do not need it to start several workers: one setting does it.
The design is recorded in [ADR 0023](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0023-multi-process-serving.md).

## 1. One process, one core

A hecate process runs one Lua state and one [reactor](../../reference/glossary.md#concurrency): the loop that waits for
network events and wakes the [coroutines](../../reference/glossary.md#concurrency) that wait for them. Thousands of
connections can be open at once, because a coroutine that waits for I/O costs almost nothing. But the coroutines share
the one Lua state and run **one at a time**. While one computes, the others wait. So one process uses one core of the
machine, however many connections it holds.

An action that spends its time waiting for a database or another service is the common case, and one process serves it
well. When the load is heavy computation, or when one core simply is not enough requests per second, you need more cores.

Think of a restaurant. One kitchen with one cook serves many tables, because the cook starts a dish, waits for the oven,
and starts another: that is the reactor. When the cook is busy all the time, you do not make the cook faster, you open a
second kitchen with its own cook.

## 2. Several processes, sharing nothing

Hecate opens more kitchens: it runs **several processes**, not several threads in one process. Threads would share a
Lua state, which needs a lock around everything, or each thread would need a state of its own, and then every message
between them needs serialising and every native module must be thread-safe. Processes are simpler and stronger: a crash
in one does not touch the others.

A server is then one **[primary](../../reference/glossary.md#concurrency)**, the process that starts and supervises the
others, and *N* **[workers](../../reference/glossary.md#concurrency)**, the processes that serve requests.

```mermaid
flowchart TD
    P["primary<br/>starts, supervises"] -->|"message pipe"| W1["worker 1<br/>own Lua state, reactor"]
    P -->|"message pipe"| W2["worker 2<br/>own Lua state, reactor"]
    P -->|"message pipe"| W3["worker 3<br/>own Lua state, reactor"]
    C["clients"] --> P
```

A worker is the same program started again, with a worker role in its environment. It builds the same application and
serves with its own state, its own reactor and its own connections. The workers **share nothing**: no memory, no
objects, no counters. This is the central choice of the design, and it has a consequence you must plan for. State that
must be shared lives outside the processes: in a database, in Redis. Hecate offers no shared memory. A counter in a Lua
table is a counter of one worker. A cache is a cache of one worker. Two requests of the same client can be served by two
different workers.

*N* is the key `server.workers`. Its default is `"auto"`: one worker per core minus one, and at least one, so that a core
is left to the primary and to the system. `1` is one process that serves by itself, with no primary and no supervision,
which the generated development and test configurations set. An application built with no configuration and no
`workers` option serves with one process.

The primary does four things. It starts the workers. It waits until each one says it is ready. It restarts a worker that
crashes. And it stops them all on request. A connection stays on the worker that took it. That balances the number of
*connections*, not the amount of *load*: a worker with several long connections can be busier than the others.

## 3. Mechanism and policy

The work is split between two packages, on a classic line: the mechanism, then the policy.

- `hecate.reactor` has the **mechanism**: the primitives that depend on the platform. `reactor.spawn` starts an operating
  system process, `reactor.ipc` makes a message pipe between processes, and a TCP option `reuseport` lets processes share
  a port. They know nothing about servers. [Run child processes and pass connections between
  processes](../concurrency-and-processes/run-processes-and-pass-connections.md) uses them by hand.
- `hecate.kernel` has the **policy**: the supervisor in the primary and the listening strategies. The supervisor starts
  the workers, waits for their readiness, restarts them with a growing delay and a limit on crash loops, watches the
  signals, and runs the rolling reload and the graceful shutdown.

An application only sees the policy, through the keys `server.workers` and `server.strategy`.

## 4. How the workers get their connections

A client connects to one address, say port 8080. Several processes must serve that one port. A **[listening
strategy](../../reference/glossary.md#concurrency)** decides how the workers obtain connections. It is the one part of the
design that depends on the platform. Everything above it, the server, the router and the actions, is the same for every
strategy. There are two.

**`round_robin`: the primary accepts and hands over.** The primary listens on the port, accepts each connection, and
passes it to the next worker in turn, through the message pipe. The passing is called a
[hand-over](../../reference/glossary.md#concurrency). It works on every platform and balances perfectly. Its price is that
the primary is in the path of every *new* connection (not of the requests that follow on the same connection).

```mermaid
sequenceDiagram
    participant C as client
    participant P as primary
    participant W as worker
    C->>P: connect
    P->>P: accept
    P->>W: hand over the connection (message pipe)
    C->>W: requests, then responses
```

**`reuseport`: every worker accepts.** Linux lets several sockets bind the same port with the option `SO_REUSEPORT`, and
the kernel spreads the new connections among them. No primary in the data path, and the best speed for a server that
opens a great many new connections per second. It exists on Linux only, balances well there, and does not elsewhere.

`server.strategy` is `auto`, which picks the default of the platform, or the name of a strategy. When the strategy you
chose is not supported, the primary falls back to `round_robin`, which works everywhere, and logs a warning with the
reason.

> [!NOTE] `reuseport` does not work yet
> It needs a version of the luv library, which hecate uses for the event loop, that exposes the option for TCP. The version
> pinned today does not. `reactor.supports_reuseport()` says so, and asking for the option raises an error that names it,
> instead of ignoring it. Until then, `auto` selects `round_robin` on Linux too. The server stays complete, and as fast
> for connections that are reused.

### Why these two

The design rests on a measurement on the three platforms, with four workers.

- **`reuseport`** balanced evenly on Linux. On macOS one worker took every connection. It does not exist on Windows. It
  is the right choice on Linux and nowhere else.
- **One listening socket shared by all workers** balanced badly on Linux and macOS, and on Windows one worker took every
  connection. It balances nowhere, so it is not offered.
- **The primary accepts and hands each connection over** balanced perfectly on all three platforms, with no native code.
  For long connections, and up to about 10,000 new connections per second, it was as fast as `reuseport`.

The hand-over has a cost in the primary: about 37 microseconds per new connection. That puts the ceiling near 27,000 new
connections per second on the test machine. On Windows the hand-over is slower, about 3,300 per second. So `round_robin`
is the default where `reuseport` does not balance, and the fallback. `reuseport` matters only on Linux, for a server that
opens more than about 10,000 new connections per second. A server whose clients reuse their connections does not.

## 5. The message pipe

Each worker has a **[message pipe](../../reference/glossary.md#concurrency)** to the primary: a connection between the
two processes that carries short string messages and, optionally, a stream. It is the same on every platform, and it
never carries your requests. These are the messages:

- `ready`, from the worker: it is ready to serve.
- `counters <requests> <connections>`, from the worker: its counters, at most once a second and only when a value
  changed. Today `connections` counts the connections the worker took from the primary, and `requests` is unknown (`-`),
  because the HTTP server keeps no request counter yet.
- `stop <seconds>`, from the primary: stop, with the grace period in seconds.
- `connection`, with a stream, from the primary (`round_robin`): a connection handed over.
- `received`, from the worker (`round_robin`): it took the stream out of the message.

The rules of the protocol are few. A worker that does not send `ready` within `ready_timeout` seconds (30 by default) of
its start is killed and counted as a crash. A worker that sees the pipe close knows the primary died: it drains and
exits, so no platform-specific protection against orphans is needed. And the primary never signals a worker directly: it
sends `stop`, and kills the process one second after the grace period if it still runs. That behaves the same on Windows,
where POSIX signals do not exist.

With `round_robin` the same pipe carries the connections. The primary keeps its own copy of each stream open until the
worker answers `received`. The reason is a property of macOS: a stream in flight in a pipe is held by no process, and
macOS discards it when another Unix socket closes, which would reset a connection during a rolling reload. The streams
held for a worker are bounded by the connections in flight to it.

## 6. Shutdown and reload

A stopping worker closes its listener and lets the requests in flight finish for the
[grace period](../../reference/glossary.md#http). Then it cancels what remains.

- With `round_robin`, the primary stops handing connections to a draining worker, so nothing is lost.
- With `reuseport`, the kernel resets the connections queued in the backlog of a socket that closes. So a rolling reload
  starts the replacement, waits for its `ready`, then stops the old one, and keeps at most one worker out of service at a
  time. This limit is documented, not hidden.

The rolling reload replaces the workers with fresh processes, one at a time. The recipe is in
[Multi-process deployment](multi-process-deployment.md#4-replace-the-workers-with-new-code). Workers inherit the whole
environment of the primary, plus a few `HECATE_WORKER_*` variables that carry their role. A worker refuses a malformed
strategy, port, host or backlog in those variables.

## 7. What exists today

The primitives (`reactor.spawn`, `reactor.ipc`) and the policy (the supervisor, the `round_robin` strategy, the keys
`server.workers` and `server.strategy`, the graceful shutdown, the rolling reload, the counters of connections) are
implemented, and `hecate serve --workers N` starts an application with `N` workers. Three things are not there. The
`reuseport` strategy is written and waits for luv. The counters of requests are not kept. And the conformance suite of
the strategies on the three platforms is not written.

## 8. Limits and what is out of scope

- A worker ignores `SIGTERM` and `SIGINT`, because a terminal sends them to the whole process group. `kill <worker pid>`
  does nothing: only the primary stops a worker.
- Windows never delivers `SIGTERM` and does not watch `SIGHUP`. A service manager that stops the primary with
  `TerminateProcess` gets no graceful shutdown: the workers see the pipe close and drain with the default grace period.
- On Linux, `SO_REUSEPORT` lets any process of the same user bind the same port and take a share of the connections. On
  a shared host, `round_robin` is the safer choice.

Not part of the design: threads for request serving; session affinity (a worker cannot hand a live connection to another
worker, so WebSocket connections stay where they started); and zero-downtime upgrades of the binary by inheriting
descriptors across a new executable.

## Going further

- [Multi-process deployment](multi-process-deployment.md): the next question. How do I start the workers, stop them
  gracefully, replace them with new code and answer a health check?
- [Run child processes and pass connections between processes](../concurrency-and-processes/run-processes-and-pass-connections.md):
  the mechanism by hand, if you want to build your own supervision.
- [The transport model](../down-to-the-network/transport-model.md): sockets, streams and back-pressure underneath.
- [Offload CPU-bound work](../concurrency-and-processes/offload-cpu-bound-work.md): when one request is heavy
  computation, a worker for it instead of a worker for the server.
- Reference: [`reactor.spawn`](../../reference/reactor/functions/spawn.md),
  [`reactor.ipc`](../../reference/reactor/ipc.md),
  [`reactor.supports_reuseport`](../../reference/reactor/functions/supports_reuseport.md),
  [`reactor.listen_tcp`](../../reference/reactor/functions/listen_tcp.md).
