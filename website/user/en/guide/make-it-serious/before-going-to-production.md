---
description: A checklist to go through before real users reach the bookshelf - the environment, error details, logging and redaction, secrets, the access log, listening and limits, workers and shutdown, the database, files and outgoing requests - with a script that checks the production configuration, and the pages of Ship it that carry each item further.
order: 8
---

# Before going to production

*My bookshelf works on my laptop. What must I check before I put it in front of real users?*

A development setup is generous. It shows the cause of an error, logs everything, serves its own contract, listens on
one process and trusts the people who call it. Production is the opposite. This page is a checklist: each item names the
key or the option that controls it, its default, and what goes wrong if you ignore it. Most defaults are already the safe
choice, and the list says which ones are and which ones you must set yourself. It closes this part of the guide: you
have a validated, configured, structured bookshelf, and this is the last look before it leaves your machine.

```mermaid
flowchart TD
    E["The environment<br/>production, not development"] --> D["Error details<br/>nothing leaks to clients"]
    D --> L["Logging<br/>the right records, no secrets"]
    L --> S["Secrets<br/>wrapped, from outside the repository"]
    S --> A["The access log<br/>and the query string"]
    A --> N["Listening and limits<br/>who may connect, how much"]
    N --> W["Workers and shutdown<br/>several processes, a clean stop"]
    W --> B["Database, files, outgoing requests<br/>TLS, secrets, bounds"]
    B --> G["Ship it<br/>the next part of the guide"]
```

Two words first. A **key** is read from the [configuration](../../reference/glossary.md#configuration), the validated
tree the process is booted with (files, environment variables, secret files), and
`Application({ configuration = configuration })` applies it. An explicit **option** of `Application` wins over its key.
Some items are options only, with no key and no environment variable: they say so. How the layers combine is in
[Configure an application](configure-an-application.md).

## Run the checks as a script

Many items of this list are values you can read from the configuration. A script that reads them is better than a human
who remembers them, and you can run it in CI against the production configuration. The bookshelf has one,
`tour/preflight.lua`. Run it with `hecate run tour/preflight.lua`.

<!-- example: examples/bookshelf-structured/tour/preflight.lua -->
```lua
-- The checks of "Before going to production", as a script that you can run
-- in CI against the production configuration. Run it from the project
-- directory: `hecate run tour/preflight.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the script runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- The environment of the deployment, as the platform sets it: the password
-- comes from outside the repository.
local variables = { HECATE_ENV = "production", HECATE_DATABASE__PASSWORD = "s3cr3t" }
local configuration = settings.load({
  directory = root .. "/config",
  getenv = function(name) return variables[name] end,
})

--- One line of the report: ok or FAIL, then what was checked.
---@param passed boolean
---@param what string
---@return string
local function report(passed, what)
  return (passed and "ok    " or "FAIL  ") .. what
end

print(report(configuration:environment() == "production", "the environment is production"))
-- Prints: ok    the environment is production
print(report(configuration:get("errors.expose_details") == false, "error details are off"))
-- Prints: ok    error details are off
print(report(configuration:get("requests.inputs") == "strict", "undeclared parameters are refused"))
-- Prints: ok    undeclared parameters are refused
print(report(configuration:get("logging.severity") ~= "debug", "the severity is not debug"))
-- Prints: ok    the severity is not debug
local sinks = configuration:get("logging.sinks")
print(report(sinks[1] == "json_lines", "the log is written as JSON lines"))
-- Prints: ok    the log is written as JSON lines
print(report(tostring(configuration:get("database.password")) == "[redacted]", "the password is wrapped"))
-- Prints: ok    the password is wrapped
print(report(not configuration:describe():find("s3cr3t", 1, true), "describe() hides the password"))
-- Prints: ok    describe() hides the password

-- The contract is not served by default in production.
reactor.run(function()
  local quiet = log.Logger({ sinks = { log.MemorySink() } })
  log.set_default(quiet)
  local client = test.boot(bookshelf.options({
    configuration = configuration,
    logger = quiet,
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }))
  print(report(client:get("/openapi.json").status == 404, "the contract is not served"))
  -- Prints: ok    the contract is not served
end)
```

Each line says `ok` or `FAIL`. Here every check passes, because `config/production.lua` and the defaults are the safe
ones, and because the script gives the password the way a platform would, from the environment. Change `production.lua`
to put `expose_details = true`, or forget the variable, and the report names what broke. Add your own lines as the
application grows. The rest of the page is the reasoning behind each line, and the items no script can read.

## 1. The environment

The [environment](../../reference/glossary.md#configuration) is the name of the deployment profile. It selects
`config/<environment>.lua`.

- [ ] **The environment is `production`.** It is the `environment` option of `config.load`, else `HECATE_ENV`, else
  `production`. A process that is told nothing runs as production.

  Check that no deployment script, image or `.env` file sets `HECATE_ENV=development` or `HECATE_ENV=test`. To fail
  fast, check `configuration:environment() == "production"` in your entry point.
- [ ] **`config/production.lua` keeps the development configuration out.** The development and test values belong in
  `config/development.lua` and `config/test.lua` only:

  - `errors.expose_details = true`;
  - `requests.inputs = "lax"`;
  - a low `server.grace_timeout`.

  Never put them in `config/default.lua`, which every environment reads.
- [ ] **Response validation is off, or on by choice.** The `validate_responses` option (no key) defaults to `true` in
  `development` and `test`, and to `false` elsewhere. Turn it on in production only if you accept its cost on every
  response.
- [ ] **The contract is served on purpose.** The `openapi` option serves `GET /openapi.json` only in the `development`
  environment by default. In production, keep it off unless your clients need it there. See
  [Serve and export the contract](serve-and-export-the-contract.md).

## 2. Error details

- [ ] **`errors.expose_details` is `false`** (the default; `HECATE_ERRORS__EXPOSE_DETAILS`). When it is `true`:

  - a 422 entry carries the message of each [violation](../../reference/glossary.md#types-and-validation);
  - a 500 carries the extension member `debug`.

  `debug` holds the error class, its message and, when the error object holds one, its traceback. For a plain Lua
  error, the message names the source file and line. `debug.message` holds the message of the error and of each of
  its causes, so the text of a wrapped driver error reaches the client too.
- [ ] **Do not rely on the boot warning alone.** The application logs a `warning` with code
  `expose_details_in_production` at boot when the key is `true`. It does so only when a `configuration` is given and
  its environment is exactly `production`.

  An environment named `staging` gives no warning. Neither does `expose_details = true` passed as an option without a
  configuration. Fail the deployment if the record appears.
- [ ] **`requests.inputs` is `strict`** (the default; `HECATE_REQUESTS__INPUTS`). A request that carries an undeclared
  query parameter is then refused with a 422. The answer names each such parameter, never its value, so a client
  learns about a misspelt parameter at once.

## 3. Logging

[Log structured records](log-structured-records.md) explains each mechanism. These are the items to check.

- [ ] **Load the configuration with `kernel.load_configuration`** (also `hecate.load_configuration`), not `config.load`
  directly. It passes `hecate.log.Secret` as the `wrap_secret` option, so every logging sink renders a secret key as
  `[redacted]`.

  `config.load` alone does the same only when `hecate.log` is already loaded. Otherwise it uses its own class. That
  class still prints `[redacted]` through `tostring`, but a sink does not recognise it as a secret.
- [ ] **Let the configuration build the logger.** An explicit `logger` option of `Application` replaces the logger
  built from the `logging.*` keys. None of them applies then, `logging.redact` included: give such a logger its own
  `redact` list.
- [ ] **Choose the severity.** `logging.severity` defaults to `informational` (`HECATE_LOGGING__SEVERITY`).

  The names are the eight severities of RFC 5424, `emergency` to `debug`; there is no `info`. `debug` in production
  records far more than you need. `logging.severities` gives one logger a severity of its own, matched exactly against
  its name.
- [ ] **Choose the sinks.** `logging.sinks` defaults to `{ "console" }`: human-readable lines on the standard output.

  - Use `json_lines` when a platform collects the logs: one JSON object per line, still on the standard output.
  - `file` needs `logging.file.path`.
  - Set `logging.async = true` to wrap each sink in an `AsyncSink` when a sink is slow, so that it does not hold up a
    request.
- [ ] **Know what `logging.async` loses.** Each `AsyncSink` queues at most 1024 records. Past that, it drops records
  silently. The sink counts them, but the logger built from the configuration gives no access to that count.
- [ ] **Own the permissions and the retention of the log file.** The `file` sink creates its file with the permissions
  the umask of the process leaves, and it never rotates the file. Set the umask, the permissions of the directory and
  the retention yourself.

### What the framework records

- [ ] **Know what the framework records.** At `informational` and above, it records:

  - the listening address (`informational`), the workers started and reloaded (`notice`), and the signals received
    (`notice`);
  - an unhandled error of an action (`error`, "unhandled error while serving a request");
  - an error the client caused (`warning`, "request refused"), with the same fields as an unhandled error;
  - an action that fails in a way the kernel does not answer itself, such as an expired deadline (`error`,
    "http.Server: the action failed"), with the method, the path without the query, and the error;
  - a failed TLS handshake (`warning`), with the address of the [peer](../../reference/glossary.md#concurrency), the
    remote end of the connection. Behind a proxy, that is the proxy's address;
  - accept failures, and connections a worker could not take (`warning`).

  The record of an unhandled error holds the method, the path **without** the query, the error class, its code, its
  message and the traceback.

  - While `errors.expose_details` is false, the `traceback` field names each cause of the error by its class and code
    only (`caused by: IntegrityViolationError (hecate.sql.IntegrityViolationError)`), never by its message.
  - With the key true (development and test), it carries the message of each cause too. A wrapped driver error then
    brings its text into the logs.
  - With the key true, an error that carries violations (a failed `check`) also logs the JSON Pointer of the first one
    in the `pointer` field. That pointer can hold a key the client sent; no message ever names it.

  Some answers are **not** logged:

  - an input the kernel refuses (422, 400 for content that is not JSON, 415), which is returned, not raised;
  - a problem with a status below 500 that an action returns or raises;
  - the requests the server refuses before any action runs (400, 408, 413, 414, 417, 431, 501).

  Only an access log sees them.

  The peer address is personal data in some jurisdictions: decide how long the records are kept.
- [ ] **Keep personal data out of paths.** The logged `path` drops the query, but not the path parameters. A route
  such as `/users/{email}` writes the email address into every record of a failed request.
- [ ] **Never log the argument of `on_error` whole.** The `on_error` option of `server` receives the error object
  itself, with its context and its causes. A connection string or a driver message can be in them. Record its class
  and its code instead.

## 4. Secrets

- [ ] **Every secret key is listed in `secrets`.** Pass the dotted paths of the leaves to `kernel.load_configuration`,
  for example `secrets = { "database.password", "session.signing_key" }`. The bookshelf does it in `settings.secrets`.

  A listed key is wrapped after validation in a [secret object](../../reference/glossary.md#configuration): `tostring`
  gives `[redacted]`, and only `reveal()` gives the value. An unknown path is an `ArgumentError` at load, so a typo
  cannot leave a key unprotected.

  A key that is not listed is an ordinary string. It is printed in full by `describe()`, in logs, and in any message
  the application builds with it. The validation errors of `config.load` never quote a value, listed or not.

  Once every secret key is listed, `configuration:describe()` is safe to log at boot.
- [ ] **Secrets come from secret files**, or else from environment variables, never from a file of the repository. A
  [secret file](../../reference/glossary.md#configuration) holds the value of one secret key. A secret key is read from:

  - the file named by `<NAME>_FILE`, for example `HECATE_DATABASE__PASSWORD_FILE`;
  - or `<secrets_directory>/<NAME>`, when the `secrets_directory` option is set, as a Docker or Kubernetes secret is
    mounted.

  A secret file wins over the environment variable. Prefer files: child processes inherit the environment, and on
  Linux `/proc/<pid>/environ` shows it.
- [ ] **Call `reveal()` at the last moment**, where the value is used (the driver, the signing function). Never store
  the revealed value in a field of a record or an error.

## 5. Redaction does not read free text

The logger redacts by **field name**, never by scanning text. This is the item that is easiest to get wrong.

- [ ] **`logging.redact` lists the names of your own sensitive fields** (`HECATE_LOGGING__REDACT`, comma separated).
  The names are added to `log.DEFAULT_REDACT`, the built-in list, which is never replaced. That list holds
  `password`, `secret`, `token`, `api_key`, `authorization`, `cookie`, `session` and others.

  Names are matched exactly, case-insensitively: `user_pin` does not match `pin`.
- [ ] **Names are matched in plain tables only.** A field nested in a plain table is redacted at any depth, up to 16
  levels: `{ headers = { authorization = token } }` is safe.

  An object with a metatable, such as `request.fields`, is not inspected, and the `json_lines` sink writes it as it
  is. Copy the fields you need into a plain table instead.
- [ ] **No secret is ever written into a message or an error message.**
  `logger:error("login failed for " .. password)` records the password. So does `error("cannot connect with " .. dsn)`:
  the message of an unhandled error is a field of the record, and the client receives it too when
  `errors.expose_details` is `true`.

  Put values in named fields, or better leave them out: `logger:warning("login failed", { user = id })`.

## 6. The access log

The framework writes no access log of its own. If you want one, pass an `on_response` hook in the `server` option of
`Application`. It receives, once per response:

- the method and the `target`;
- the status;
- the bytes sent and the duration;
- `failed`: the response was not sent completely;
- `refused`: the server answered before any action ran.

The items below apply to that hook.

- [ ] **Strip the query from `target` before you record it.** `target` is the request target as received, query
  included. A query string can carry a token (`?access_token=...`), an email address or a reset code.

  Record the part before `?`, as the records of the framework do. Or record only the query parameters you know to be
  harmless.
- [ ] **Do not record request headers or content.** The redaction list matches field names, so `Authorization` and
  `Cookie` are hidden only under those names, in a plain table.
- [ ] **Keep the hook cheap**, or hand the record to an `AsyncSink`: it runs on every response. An error raised by the
  hook is discarded, so test it.

## 7. Listening and limits

- [ ] **The server listens where you mean it to.** `host`, an option of `server` with no configuration key, defaults
  to `127.0.0.1`: this machine only.

  In a container, set `server = { host = "0.0.0.0" }` (or `"::"`), or a published port answers nothing. The host must
  be a numeric address. A name is refused, because it would bind every address it resolves to.
- [ ] **Bound the number of connections.** `max_connections`, an option of `server` with no configuration key, has no
  default limit. Set one below the descriptor limit of the process (`ulimit -n`), leaving room for the database and
  outgoing connections.
- [ ] **Bound the time of an action.** The server has no timeout on the action. Wrap slow work in
  `reactor.deadline`, in the action or in a filter, so that a stuck dependency does not hold a connection forever.

  Catch the `DeadlineExceededError` and answer 503 or 504 yourself. Uncaught, it gives a generic 500 and a log record
  with no traceback. [Deadlines and cancellation](../concurrency-and-processes/deadlines-and-cancellation.md) shows how.
- [ ] **Check the content and time limits.** Two bounds apply to every request:

  - request content is limited to 1 MiB (`max_content`, a 413 beyond it);
  - the content of a request must arrive within 300 seconds of its [head](../../reference/glossary.md#http), its start
    line and fields (`request_timeout`, a 408 beyond it).

  They apply to the whole server. Raise them only if a route such as an upload needs it, and accept that every route
  gets the higher bound. Every bound and its default is in
  [Set limits, timeouts and TLS on the HTTP server](../ship-it/http-limits-timeouts-and-tls.md).
- [ ] **Lower the nesting depth if your documents are shallow.** `limits.max_depth` (default 1000, the ceiling;
  `HECATE_LIMITS__MAX_DEPTH`) bounds the nesting accepted by `hecate.json` and `hecate.schema` together. A lower value
  makes a hostile, deeply nested document cheaper to refuse.
- [ ] **List the browser origins that may call the API, and no others.** CORS is off until you enable it
  (`cors.enabled`, `HECATE_CORS__ENABLED`) and allows no origin by default. Enable it only when a browser application
  served from another origin calls the API. List its origins exactly as the browser writes them
  (`https://app.example.com`), and only the methods and header fields it needs. Never `*` for an API that uses
  credentials: boot refuses it. See
  [Use the shipped CORS filter](../handle-real-traffic/filters.md#use-the-shipped-cors-filter).
- [ ] **With TLS, bound the handshakes.** `max_handshakes`, `handshake_timeout` and `max_handshake_bytes` limit what a
  silent or slow client can hold before its first request. See the TLS section of
  [the limits page](../ship-it/http-limits-timeouts-and-tls.md).

## 8. Workers and shutdown

- [ ] **Choose the number of workers.** `server.workers` defaults to `"auto"`: one worker per core minus one, at least 1
  (`HECATE_SERVER__WORKERS`; `1` means one process serving by itself, as in the generated development and test
  configurations; `hecate serve --workers N` sets it for a run).

  Above 1, the [primary](../../reference/glossary.md#concurrency), the process that starts and supervises the workers,
  starts that many [workers](../../reference/glossary.md#concurrency). It spreads the connections with
  `server.strategy`, the [listening strategy](../../reference/glossary.md#concurrency) (`auto` is `round_robin` until
  `reuseport` is supported). See [Multi-process deployment](../ship-it/multi-process-deployment.md).
- [ ] **State is not kept in the process.** Each worker is a separate process. The bookshelf of this part keeps its
  books in memory, so with several workers each one has its own shelf and a book added through one is unknown to the
  others. Run one worker until the state is in a database, or anywhere all the workers share.
- [ ] **Signals reach the process.** Run the application as the first process of the container, or behind an init that
  forwards signals.

  - `SIGTERM` and `SIGINT` start a graceful shutdown; a second one stops at once.
  - With several workers, `SIGHUP` replaces them one at a time with workers running the new code. With one process, it
    is ignored.
  - Windows delivers no `SIGTERM`: there, only Ctrl+C stops gracefully.
- [ ] **Keep signal handling on.** With `signals = false`, the application does not watch signals. An ordinary process
  then ends on `SIGTERM` without draining. The first process of a Linux container ignores it, so nothing happens until
  the platform kills it at its timeout.
- [ ] **`server.grace_timeout` is shorter than the stop timeout of the platform.** It is the
  [grace period](../../reference/glossary.md#http), and defaults to 30 seconds (`HECATE_SERVER__GRACE_TIMEOUT`). On
  `SIGTERM` or `SIGINT`, the requests in flight get that long to finish, then they are cancelled.

  `docker stop` waits 10 seconds before it kills the process, Kubernetes 30 seconds by default. With the defaults of
  both, the platform kills the process before hecate is done. Set the key a few seconds below the platform's timeout,
  or raise the platform's.

## 9. The database, files and outgoing requests

Skip what your application does not use. The pages of [Handle real traffic](../handle-real-traffic/index.md) show
each package; these are the items to check before production.

### Connections

- [ ] **The connection URL is a secret.** It holds the password. Keep it in a key listed in `secrets`, and call
  `reveal()` only where the pool is created. A field named `url` or `database_url` is **not** in
  `log.DEFAULT_REDACT`: never log it, or add its name to `logging.redact`. A `sql.Pool` keeps its URL in a field, so
  never log the pool object either.
- [ ] **Percent-encode the password in the URL.** `/`, `?`, `#`, `@` and `%` are written `%2F`, `%3F`, `%23`, `%40`
  and `%25`.
- [ ] **`hecate migrate` gets the URL from a file or the environment.** Use `database_file` in `hecate.project.lua`
  (keep that file out of the repository) or `HECATE_DATABASE_URL`. A `--database` option shows in the process list.
- [ ] **TLS is on for a database on another host.** [PostgreSQL](../handle-real-traffic/use-postgresql.md) and
  [MySQL or MariaDB](../handle-real-traffic/use-mysql.md) require a verified certificate for any host that is not
  local. Check that no URL carries `sslmode=disable`, `sslmode=prefer` or `tls=false`.
  [Redis](../handle-real-traffic/use-redis.md) is the opposite: it connects **without** TLS unless you write
  `rediss://` or set `tls`.
- [ ] **The application's database user has only the rights it needs.** Run the migrations with another user, one that
  may change the database schema.

### Bounds

- [ ] **Bound the time of a statement.** The drivers set no statement timeout. Use `reactor.deadline` around the work,
  or a limit of the server (for PostgreSQL, the `statement_timeout` entry of the `parameters` connection option).
- [ ] **Size the pools together.** `max_size` (default 10) is per pool, and each worker has its own pools. Workers
  multiplied by `max_size` must stay below the connection limit of the server. `acquire_timeout` (default 30 seconds)
  raises `PoolTimeoutError` when no connection is free.
- [ ] **Bound the size of a result.** `max_rows`, a connection option of the three SQL drivers, is unbounded by
  default. Page every list a client can ask for.

### What reaches the logs

- [ ] **Never write a value into the text of a statement.** Bind it. At `debug` severity every statement is logged
  (`sql.query`, its text, never its parameters), so a literal written into the text is logged with it. From one second
  a statement also gives `sql.slow_query` (`warning`), which holds the text only at `debug`. The drivers log through
  `log.default()`: with a `logger` option of `Application`, give the drivers that logger too.
- [ ] **A database error message can quote what was sent.** It is then in the record of an unhandled error. SQLite
  quotes a bound JSON path or full-text query that it cannot read, PostgreSQL quotes the name of a role or of a
  configuration parameter that does not exist, and Redis quotes the arguments of an unknown command and the text of a
  script error. Validate such a value before you send it, or catch the error.
- [ ] **Validate a value before you build a query with it.** The error of a query operation that refuses an argument,
  such as `limit`, can quote that argument.

### Files and outgoing requests

- [ ] **Send a file named by a client with `http.file.response`**, from a directory that untrusted users cannot write
  to. It reads the file whole, up to `max_size` (16 MiB by default), and refuses hidden names unless `allow_hidden` is
  set. Send an upload as an attachment.
- [ ] **A URL chosen by a client gets `check_address`.** Without it the HTTP client connects anywhere, your own
  network included. See [Refuse internal addresses](../handle-real-traffic/use-the-http-client.md#refuse-internal-addresses).

## What you have now

You have a list of what a development setup gets away with and a production setup cannot, each item with its key and
its default, and a script that reads the configuration and says which items fail. What the list cannot check for you is
what you write: no secret in a message, no personal data in a path, a deadline around slow work.

## Going further

You leave this part with an application that is validated, configured, structured and documented. The next part,
[Ship it](../ship-it/index.md), takes it to a machine. Each page carries some of the items above further.

- [Set limits, timeouts and TLS on the HTTP server](../ship-it/http-limits-timeouts-and-tls.md): every bound of
  section 7 with its default, and how to serve HTTPS (what a certificate is, why a client trusts it).
- [Deliver to a server](../ship-it/deliver-to-a-server.md): build a release archive, run it as a systemd service, switch
  versions with a symbolic link and roll back, with a reverse proxy in front for TLS.
- [Run with Docker Compose](../ship-it/run-with-docker-compose.md): the images, a development setup that reloads on
  change, and a locked-down production setup. This is where `host = "0.0.0.0"` and secret files come from.
- [Multi-process deployment](../ship-it/multi-process-deployment.md): the workers and the signals of section 8 in
  depth, a graceful stop, a rolling reload, and the health check of a container platform.

Back in this part:

- [Configure an application](configure-an-application.md): the layers behind every key named here, and the secret files.
- [Log structured records](log-structured-records.md): sinks, redaction by name, the request id and the volume limits.
- [Answer errors with problem details](map-domain-errors-to-problem-details.md): what `expose_details` adds to an answer.
- [Handle real traffic](../handle-real-traffic/index.md): the questions that come once real clients use the API.
