---
description: Serve the bookshelf with several worker processes, stop it gracefully without losing a request, replace its workers with new code without downtime, and answer the health checks of a container platform with a plain route.
order: 6
---

# Multi-process deployment, graceful shutdown and health checks

*How do I run my application on several cores, stop it without losing requests, update it without downtime, and let my
platform know it is alive?*

This page is the recipe. It follows one process from its start to its stop, with the bookshelf of
`examples/bookshelf-shipped`. If you wonder why hecate runs several processes that share nothing, read
[Multi-process serving](multi-process-serving.md): here is the short version. A process uses one core. The **primary** is
the process you start, and it starts **[workers](../../reference/glossary.md#concurrency)**, copies of the same program
with their own memory, that serve the requests. The primary supervises them.

```mermaid
flowchart TD
    S["start: hecate serve"] --> B["primary boots the application once"]
    B --> W["primary starts N workers"]
    W --> R["workers report ready"]
    R --> V["serving"]
    V -->|"SIGHUP"| U["rolling reload"]
    U --> V
    V -->|"SIGTERM, SIGINT"| D["grace period, then exit"]
```

## 1. Start several workers

Set the number of workers in the [configuration](../../reference/glossary.md#configuration), with the key
`server.workers`. The key defaults to `"auto"`: one worker per core minus one, and at least one. The development and test
configurations of a generated project set it to `1`. Production is the default environment, and the bookshelf sets it
explicitly in `config/production.lua`:

<!-- example: examples/bookshelf-shipped/config/production.lua -->
```lua
-- Configuration of the production environment (the default one): several
-- workers, a bound on the connections, a grace period shorter than the stop
-- timeout of the platform. The address and the secrets of the deployment
-- come from HECATE_* variables.
return {
  http = { max_connections = 800 },
  server = { workers = "auto", grace_timeout = 20 },
}
```

There are three ways to set the number, from the weakest to the strongest: a file of `config/`, the variable
`HECATE_SERVER__WORKERS=4`, and the `workers` option of `Application` in code, which wins. `hecate serve --workers 4`
sets the variable for the application. The `main.lua` you saw in
[the first page of this part](http-limits-timeouts-and-tls.md#3-set-the-limits-of-the-bookshelf) does not change: the
process you start becomes the primary when `workers` is above 1, and it starts that many workers, each one the same
program started again with a worker role in its environment. A worker builds the same application, and its own `serve()`
detects the role and serves.

Try it from the project directory, with a port that is free on your machine:

```sh
HECATE_SERVER__WORKERS=2 HECATE_HTTP__PORT=18080 lua main.lua
```

The primary logs what it does (the lines are shortened; the times and the extra fields are left out):

```text
NOTICE kernel.Application: starting 2 workers (strategy round_robin)
INFORMATIONAL http.Server: listening on 127.0.0.1:18080 (loopback only)
INFORMATIONAL http.Server: listening on 127.0.0.1:18080 (loopback only)
```

Notice the first line: two workers and a strategy, `round_robin`, which is how the primary hands the connections to the
workers ([Multi-process serving](multi-process-serving.md#4-how-the-workers-get-their-connections) explains it). The two
"listening" lines are the workers: each one built its own server.

Before it starts any worker, the primary boots the application once. A configuration error, a missing service or a wrong
route declaration is therefore reported once, by the primary, and not once per worker. The primary also checks the
`server` options before it starts anything: a typo in a limit stops the boot, not the workers one by one.

### When a worker dies

The primary restarts a worker that exits, after a delay that starts at 0.1 seconds and doubles up to 10 seconds. A worker
that does not report that it is ready within `ready_timeout` seconds (30 by default) is killed and counted as a crash.
After 5 crashes within 60 seconds, `serve` raises a `SupervisorError` with the reason `crash_loop`: a program that
crashes on boot is not restarted for ever. With the option `on_crash_loop = "degrade"`, the primary
keeps restarting at the longest delay instead.

A worker starts from the `worker_command` option, which defaults to the interpreter, the main script and the arguments
of the primary. Give it when the program was not started as a script, for example when Lua is embedded in another
program.

## 2. Choose the listening strategy

`server.strategy`, or the `strategy` option, says how the workers obtain connections. The values are `auto` (the
default), `round_robin` and `reuseport`. `auto` is `round_robin` today. `round_robin`: the primary accepts each
connection and hands it over to the next worker, and it works everywhere. `reuseport`: each worker accepts on its own
socket; it needs a version of the luv library that does not exist yet. When the chosen strategy is not supported, the
primary logs a warning and uses `round_robin`. Nothing else in your code depends on the strategy.

> [!NOTE] See more: the two strategies
> [Multi-process serving](multi-process-serving.md) explains both, with the measurement that chose them, the cost of the
> hand-over in the primary, and why `reuseport` is only for Linux servers that take thousands of new connections per
> second.

## 3. Stop gracefully

Stopping a server badly cuts the requests in flight: a client that was waiting for its answer gets a broken connection.
A *graceful* stop does it in order. The server stops accepting new connections, lets the requests in flight finish, and
only then exits. The time it allows is the **[grace period](../../reference/glossary.md#http)**.

```mermaid
sequenceDiagram
    participant O as platform or Ctrl+C
    participant P as primary
    participant W as workers
    O->>P: SIGTERM (or SIGINT)
    P->>W: stop, with the grace period
    Note over W: close the listener,<br/>finish the requests in flight
    W->>P: exit
    P->>O: exit
    Note over P,W: after the grace period, what remains is cancelled,<br/>and a worker still running is killed one second later
```

On `SIGINT` (Ctrl+C) or `SIGTERM` (what `docker stop`, `systemctl stop` and Kubernetes send), `serve` stops accepting
connections and lets the requests in flight finish for `server.grace_timeout` seconds. The default is 30
(`HECATE_SERVER__GRACE_TIMEOUT`), and the bookshelf sets 20. Then it cancels what remains and returns. A second signal
during the drain stops at once.

- With one process, the server drains its own requests.
- With workers, the primary sends each worker a `stop` message with the grace period, and kills those still running one
  second after it.
- A worker ignores `SIGINT` and `SIGTERM`: a terminal sends them to the whole process group, and only the primary
  decides. `kill` on the process id of a worker does nothing.

The primary logs the end of a run:

```text
NOTICE kernel.Application: signal received, shutting down gracefully
```

The signals are watched by default. In tests, or when you embed the application, pass `signals = false` and stop it
yourself with `app:shutdown(grace_timeout?)` from another computation, as the scripts of `tour/` do. Keep the grace period
**shorter than the stop timeout of your platform**: if the platform kills the container first, the requests in flight are
cut anyway. `docker stop` waits 10 seconds by default, Kubernetes 30, the unit made by `hecate generate systemd` 35, and
the `stop_grace_period` of the Compose file of
[Run an application with Docker Compose](run-with-docker-compose.md#4-production-an-image-built-in-two-stages) is 30.
That is why the production configuration of the bookshelf says 20.

> [!WARNING] Windows
> Windows never delivers `SIGTERM`. Only Ctrl+C (`SIGINT`) stops gracefully. A service manager that ends the primary with
> `TerminateProcess` gets no graceful shutdown. The workers see their message pipe close and drain with the default
> grace period.

## 4. Replace the workers with new code

A **rolling reload** replaces the workers one at a time, with no worker missing from the rotation, so that the new code
serves while the old one still does. Send `SIGHUP` to the primary: `systemctl reload bookshelf` does it, or
`kill -HUP <pid of the primary>`. In code, call `app:reload({ grace_timeout?, ready_timeout? })` from a computation of the
primary.

```mermaid
sequenceDiagram
    participant P as primary
    participant N as new worker
    participant O as old worker
    P->>N: start (the code on disk now)
    N->>P: ready
    Note over P: the new worker joins the rotation
    P->>O: stop, with the grace period
    O->>P: exit
    Note over P,O: then the same for the next worker
```

For each worker the primary starts a fresh process from the same command, waits until it is ready, adds it to the
rotation, then stops the old one with the grace period. The reload of the two workers above logs:

```text
NOTICE kernel.Application: reloading the workers
INFORMATIONAL kernel.Supervisor: the replacement is ready (worker 1)
INFORMATIONAL kernel.Supervisor: stopping the replaced worker (worker 1)
INFORMATIONAL kernel.Supervisor: the replaced worker has exited (worker 1)
INFORMATIONAL kernel.Supervisor: the replacement is ready (worker 2)
INFORMATIONAL kernel.Supervisor: stopping the replaced worker (worker 2)
INFORMATIONAL kernel.Supervisor: the replaced worker has exited (worker 2)
NOTICE kernel.Application: workers reloaded
```

Notice the order: each replacement is *ready* before its predecessor is *stopped*. At no moment is a worker missing.

- A replacement that exits or is not ready in time aborts the reload: the old worker keeps serving, and the workers
  already replaced stay replaced. The log says `reload_failed`.
- A second reload while one runs, or a reload during a shutdown, is refused with a warning. A `SIGHUP` that arrives after
  `SIGINT` or `SIGTERM` is ignored without one.
- With one process, `SIGHUP` is ignored. On Windows it is not watched.

A reload replaces the *processes*, and each new one runs the code on disk in the directory where the primary runs. It
picks up changed files in that directory. It does not follow a new `current` link of a
[release directory](deliver-to-a-server.md#4-deploy-a-release): to switch to another release, restart the service.

## 5. Answer health checks

A container platform asks every instance "are you alive?" and sends traffic only to those that say yes. Hecate has no
built-in health endpoint. A health check is a plain route that answers `200`, and the bookshelf has one in
`src/bookshelf/init.lua`:

<!-- example: examples/bookshelf-shipped/src/bookshelf/init.lua -->
```lua
-- The application of bookshelf: a health check, the authors and the books.
local schema = require("hecate.schema")
local hecate = require("hecate")
local authors = require("bookshelf.authors")
local books = require("bookshelf.books")
local catalogue = require("bookshelf.catalogue")

local app = {}

--- The route module of the health check.
---@return hecate.kernel.RouteModule
function app.health_routes()
  local health = hecate.routes("health")
  health:get("/health", {
    name = "health.check",
    summary = "Liveness probe",
    responses = { [200] = schema.object({ status = schema.string() }) },
    action = function() return { status = "ok" } end,
  })
  return health
end

--- The route modules of the application over a catalogue.
---@param shelf? shipped.Store  default: a new, empty catalogue
---@return hecate.kernel.RouteModule[]
function app.routes(shelf)
  shelf = shelf or catalogue.new()
  return { app.health_routes(), authors.routes(shelf), books.routes(shelf) }
end

--- Builds the application. `options` are those of `hecate.Application`.
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.Application
function app.application(options)
  -- The contract is served at `/openapi.json` in development only (the
  -- default of the `openapi` option), for the viewer of the guide.
  local merged = {
    routes = app.routes(),
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.Application(merged)
end

return app
```

`curl http://127.0.0.1:8080/health` answers `{"status":"ok"}`. Point the probe of your platform at it: the `healthcheck`
of a Compose service, the `livenessProbe` of Kubernetes, the health check of a load balancer. What it tells the
platform is two things:

- **The process serves requests.** With workers, the probe reaches whichever worker gets the connection, as any request
  does.
- **During a graceful shutdown the listener is closed.** A new probe cannot connect, while the requests in flight
  finish. The platform sees the instance leave before it stops.

What does not exist yet:

- a readiness probe that reports a worker that is draining, or checks a database or another dependency. An action can
  make the checks you need itself, bounded with `reactor.deadline`;
- an endpoint for the counters that the primary keeps per worker (`Supervisor:counters()`, in the primary only).

## Going further

- [Multi-process serving](multi-process-serving.md): why the workers share nothing, the two strategies, and the message
  pipe the primary uses to talk to them.
- [Deliver to a server](deliver-to-a-server.md): `systemctl reload` and `stop`, and the release directories.
- [Run an application with Docker Compose](run-with-docker-compose.md): the same signals in a container, and the
  `stop_grace_period` that goes with the grace period.
- [Set limits, timeouts and TLS](http-limits-timeouts-and-tls.md): the bounds that every worker applies.
- [Configure an application](../make-it-serious/configure-an-application.md): the `server.*` keys and the layers that
  set them.
- [Before going to production](../make-it-serious/before-going-to-production.md): the checklist for workers, signals and
  the grace period.
