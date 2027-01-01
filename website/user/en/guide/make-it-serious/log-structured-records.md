---
description: Make the bookshelf tell you what it did - write structured records with hecate.log, choose a severity and a sink, tag every record of a request with its id, hide passwords and tokens by name, and keep the volume under control.
order: 5
---

# Log structured records

*When something happens in my application, how do I find out afterwards, in a form I can search, without writing a secret into a file?*

The bookshelf already writes to its log without you asking. The framework logs a refused request, a failed handshake, a
`500`. Your own code has things to say too: a book was added, a query was slow. This page shows how to say them so that
a person can read them and a program can search them, how to tag every record of one request with the same id, and how
to make sure that a password never reaches the log. The code continues the project of
[Configure an application](configure-an-application.md): `examples/bookshelf-configured`.

## 1. A record, not a line of text

An old-style log is a sentence: `User ada failed to log in from 10.0.0.5 after 3 tries`. To count the failures of one
user, a program has to parse English. A **record** is the same event with its parts kept apart: a message that never
changes (`login failed`), and **fields** with names (`user`, `address`, `tries`). A program reads the fields. A person
reads the message.

```mermaid
flowchart TD
    C["your code<br/>logger:warning(message, fields)"] --> S{"urgent enough?<br/>the severity of the logger"}
    S -->|"no"| D["dropped<br/>nothing is built"]
    S -->|"yes"| R["record<br/>message, fields, context"]
    R --> X["redaction<br/>secrets hidden"]
    X --> K1["sink: console"]
    X --> K2["sink: JSON lines"]
    X --> K3["sink: file"]
```

A **logger** takes the call and decides whether to keep it. A **[severity](../../reference/glossary.md#logging)** is the
urgency of a record. The logger has one, and records only what is at least as urgent. What it keeps becomes a record,
the secrets are hidden, and the record goes to its **sinks**: objects that write it somewhere (the screen, a file, a
collector). The next sections follow the picture, from the call to the sink.

## 2. Write a record

The script `tour/logging.lua` writes records through a logger whose sink collects the lines it would write, so that you
can read them. Run it from the project directory with `hecate run tour/logging.lua`.

<!-- example: examples/bookshelf-configured/tour/logging.lua -->
```lua
-- What a log record is: a message, named fields and a context, written as
-- JSON by a sink. Run it from the project directory:
-- `hecate run tour/logging.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")

--- Rewrites a JSON line as indented JSON, members in alphabetical order, so
--- that the output is the same on every run.
local function pretty(line)
  return json.encode(json.decode(line), { pretty = true, canonical = true })
end

-- The lines that the sink writes. A real process writes them to its output.
local lines = {}
local sink = log.JsonLinesSink({
  output = function(line) lines[#lines + 1] = line end,
})
-- A fixed clock keeps the timestamp the same on every run.
local logger = log.Logger({
  name = "bookshelf",
  sinks = { sink },
  clock = function() return 1764633600 end,
})

-- A record is a message and named fields, not a sentence to parse.
logger:warning("slow query", { millis = 120, table = "books" })
print(pretty(lines[1]))
-- Prints: {
--   "code": 4,
--   "fields": {
--     "millis": 120,
--     "table": "books"
--   },
--   "logger": "bookshelf",
--   "message": "slow query",
--   "severity": "warning",
--   "timestamp": "2025-12-02T00:00:00Z"
-- }

-- The severity of the logger is the least urgent one it records.
logger:debug("not recorded")
print(#lines, logger:is_enabled("debug"), logger:is_enabled("warning"))
-- Prints: 1	false	true

-- A child logger adds a context to every record it writes.
local importer = logger:with_context({ job = "import-2026-12" })
importer:informational("started", { rows = 3 })
print(pretty(lines[2]))
-- Prints: {
--   "code": 6,
--   "context": {
--     "job": "import-2026-12"
--   },
--   "fields": {
--     "rows": 3
--   },
--   "logger": "bookshelf",
--   "message": "started",
--   "severity": "informational",
--   "timestamp": "2025-12-02T00:00:00Z"
-- }
```

Look at the first record. The message is `slow query`, a constant. The data is in `fields`: `millis` and `table`. The record
also has the `severity` (`warning`) and its `code` (4), the `logger` that wrote it, and a `timestamp` in UTC. A `JsonLinesSink`
writes one such object per line, which is what a log platform expects. (The script rewrites the line as indented JSON
with sorted members only so that you can read it. A real sink writes one compact line.)

The severities are the eight of [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424), from the most urgent to the least:
`emergency`, `alert`, `critical`, `error`, `warning`, `notice`, `informational` and `debug`. There is no `info`.
Each one is a method of the logger: `logger:warning(message, fields?)`. The default severity of a logger is
`informational`. The second print shows the rule: with `informational` the `debug` call built nothing, so there is still
one line, and `is_enabled` tells you in advance whether a call would be recorded, which is useful before you build an
expensive field.

Two rules for a good record:

- **The message is constant.** Put the data in the fields, never in the text. `logger:warning("slow query", { millis =
  120 })` can be counted. `logger:warning("slow query took " .. millis)` cannot.
- **A field is a name and a value** (a string, a number, a boolean, or a table of them). The fields are not validated, so
  keep the names stable: they are the columns of your log.

The last record of the script has a `context`. A **logger context** is a set of fields that a logger adds to every record
it writes. `with_context(fields)` returns a child logger that carries them, and the child shares the sinks of its
parent. This is how a job, a request or a connection tags what it logs. The next section shows a better way for
requests.

> [!NOTE] See more: errors in records
> The logger has no special handling of error objects: the message must be a string. To log a failure, put the stable
> data in fields, for example `{ code = err.code }`. The [specification](https://github.com/hecate-framework/hecate/blob/main/docs/architecture/logging.md) explains why
> and what is not provided yet.

## 3. Choose where records go: the sinks

A sink is any object with a `write(record)` method that does not suspend. Four are provided:

- `ConsoleSink` writes one human-readable line per record: `timestamp SEVERITY [logger] message key=value ...`, with
  control characters escaped. It is for a person at a terminal. A table in a field is shown as `{...}`.
- `JsonLinesSink` writes one JSON object per line, as above. It is for a machine.
- `FileSink` appends JSON lines to a file, synchronously. It does not rotate the file and creates it with the
  permissions the process leaves; call `close()` at the end.
- `MemorySink` keeps the records in memory. It is for tests.

You rarely build them by hand in an application. The framework keys of the previous page do it: `logging.sinks` names
them (`console`, `json_lines`, `file`), `logging.severity` sets the severity, and `logging.severities` gives one named
logger a severity of its own. The bookshelf uses them already. `config/development.lua` sets `logging.severity` to
`debug`, and `config/production.lua` sets `logging.sinks` to `json_lines` for the collector. The kernel builds the logger
from these keys at boot and installs it as the **default logger**, `log.default()`, which any code can ask for when it
logs. That is how the domain of the bookshelf writes its records:

```lua
log.default():informational("book added", { book_id = book.id, isbn = book.isbn })
```

Without a configuration, `log.default()` is a console logger on the standard error stream at `informational`, so a
`500` is never silent. Ask for the logger when you log, not once at load time, so that you get the one the application
installed.

## 4. Tag every record of a request

When two clients use the bookshelf at once, their records interleave. To read the story of one request, every record it
produces must carry the same id. Passing a logger with a context down through every function would work, and would be
tiresome. hecate offers a better tool: the **[ambient context](../../reference/glossary.md#concurrency)**, a set of
bindings that a running computation sees, and that the computations it starts inherit. `log.bind(fields, fn)` runs
`fn` with `fields` added to every record logged meanwhile, **by this code, by what it calls, and by the computations it
forks**. Nobody passes anything.

A [filter](../handle-real-traffic/filters.md) is the place to bind it, because a filter wraps every request. This is
`src/bookshelf/request_context.lua`:

<!-- example: examples/bookshelf-configured/src/bookshelf/request_context.lua -->
```lua
-- A filter that tags every log record of a request with the id of the
-- request, so that the records of one request can be found together.
local log = require("hecate.log")

local request_context = {}

--- A filter. The id is the value of the header field `X-Request-Id` when the
--- client sent one, else a number that counts the requests of this process.
---@return hecate.kernel.Filter
function request_context.filter()
  local count = 0
  return {
    handle = function(_, request, next)
      count = count + 1
      local id = request.fields:get("X-Request-Id") or ("r-" .. count)
      -- Everything logged while `next` runs, by this request and by the
      -- computations it starts, carries `request_id`.
      return log.bind({ request_id = id }, next, request)
    end,
  }
end

return request_context
```

A filter is a table with a `handle(self, request, next)` function. This one reads the id that the client sent in
`X-Request-Id`, or counts requests, then calls `next(request)` (the rest of the chain, then the action) inside
`log.bind`. The application lists it among its global filters, so every request goes through it. Section 7 of
[Configure an application](configure-an-application.md) showed `main.lua`; the filter is added where the options of the
application are assembled, in `src/bookshelf/init.lua`.

```mermaid
sequenceDiagram
    participant C as client
    participant F as filter
    participant A as action
    participant D as domain
    C->>F: POST /books, X-Request-Id req-42
    F->>A: log.bind(request_id = req-42)
    A->>D: add_book
    D-->>D: logs "book added"
    Note over D: the record carries request_id req-42
```

The domain knows nothing about request ids. It logs `book added`, and the record comes out tagged. The script
`tour/request_log.lua` boots the bookshelf with a logger that collects its records and sends two requests.

<!-- example: examples/bookshelf-configured/tour/request_log.lua -->
```lua
-- The records of a request: the same id on all of them. Run it from the
-- project directory: `hecate run tour/request_log.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Rewrites a JSON line as indented JSON, members in alphabetical order, so
--- that the output is the same on every run.
local function pretty(line)
  return json.encode(json.decode(line), { pretty = true, canonical = true })
end

-- The records of the application, as lines of JSON. A fixed clock keeps the
-- timestamp the same on every run.
local records = {}
local logger = log.Logger({
  name = "bookshelf",
  clock = function() return 1764633600 end,
  sinks = { log.JsonLinesSink({ output = function(line) records[#records + 1] = line end }) },
})
-- The domain asks `log.default()`. A real application has the logger that
-- the kernel builds from the `logging.*` keys installed at boot.
log.set_default(logger)

reactor.run(function()
  local client = test.boot(bookshelf.options({ logger = logger }))
  client:post("/authors", { json = { name = "Frank Herbert" } })

  -- The filter of the bookshelf tags every record of a request with its id.
  -- The domain logs a book added; the id is the one the client sent.
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
    fields = { ["X-Request-Id"] = "req-42" },
  })
  print(pretty(records[1]))
  -- Prints: {
  --   "code": 6,
  --   "context": {
  --     "request_id": "req-42"
  --   },
  --   "fields": {
  --     "book_id": 1,
  --     "isbn": "9780441172719"
  --   },
  --   "logger": "bookshelf",
  --   "message": "book added",
  --   "severity": "informational",
  --   "timestamp": "2025-12-02T00:00:00Z"
  -- }

  -- A request that breaks the contract is refused before the action runs:
  -- the kernel records it, with the same kind of context.
  client:post("/books", {
    json = { title = "" },
    fields = { ["X-Request-Id"] = "req-43" },
  })
  print(pretty(records[2]))
  -- Prints: {
  --   "code": 4,
  --   "context": {
  --     "request_id": "req-43"
  --   },
  --   "fields": {
  --     "codes": [
  --       "required",
  --       "required",
  --       "min_length"
  --     ],
  --     "method": "POST",
  --     "path": "/books",
  --     "reason": "invalid_input",
  --     "status": 422
  --   },
  --   "logger": "bookshelf",
  --   "message": "request refused",
  --   "severity": "warning",
  --   "timestamp": "2025-12-02T00:00:00Z"
  -- }

  -- A book refused by the domain (a duplicate ISBN) is a problem below 500:
  -- a normal answer, so it logs nothing.
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  print(#records)
  -- Prints: 2
end)
```

Notice the first record. The domain wrote `book_id` and `isbn`; the **context** holds `request_id: req-42`, which came
from the filter, and the code that logged never mentioned it. The second record is the framework's. A request that
breaks the contract never reaches your action, and the kernel logs the refusal at `warning` with the method, the path
**without its query string**, the status, a `reason` and the violation `codes`, never a value. It carries the id of its
own request. Finally the script counts the records after a duplicate ISBN: still two. A problem below `500` is a normal
answer, not an incident, and logs nothing. An error that is not a problem, or a `500`, is logged at `error` with the
cause and the traceback.

A logger's own context wins over the ambient one, and `log.bind` must run in a computation that the reactor manages,
which every request and every `reactor.run` is.

> [!NOTE] See more: the ambient context
> `log.bind` is the logging face of a general mechanism: values that a computation sees and that its children inherit,
> an exception to passing everything explicitly. [The concurrency model](../concurrency-and-processes/concurrency-model.md)
> says how a forked computation inherits them, and why they are immutable.

## 5. Hide what must never be written

A log is read by more people than the database is, and kept longer. Three leaks are classic: a password in a field, an
`Authorization` header copied into a record, and a token interpolated into a message. The first two have a tool. The
third has a rule.

The script `tour/redaction.lua` shows the tools.

<!-- example: examples/bookshelf-configured/tour/redaction.lua -->
```lua
-- What never reaches the log: secrets, by name and by wrapper. Run it from
-- the project directory: `hecate run tour/redaction.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")

local lines = {}
local sink = log.JsonLinesSink({
  output = function(line) lines[#lines + 1] = line end,
})
-- The names of `log.DEFAULT_REDACT` are protected: this is what the logger of
-- the application is built with.
local logger = log.Logger({ sinks = { sink }, redact = log.DEFAULT_REDACT })

--- The `fields` of the last record, as indented JSON.
local function last_fields()
  local record = json.decode(lines[#lines])
  return json.encode(record.fields, { pretty = true, canonical = true })
end

-- By name, at any depth, whatever the case of the name.
logger:error("login failed", {
  user = "ada",
  password = "hunter2",
  headers = { Authorization = "Bearer abc.def" },
})
print(last_fields())
-- Prints: {
--   "headers": {
--     "Authorization": "[redacted]"
--   },
--   "password": "[redacted]",
--   "user": "ada"
-- }

-- By wrapper: a `Secret` is hidden under any name.
logger:error("payment refused", { card = log.Secret("4111 1111 1111 1111") })
print(last_fields())
-- Prints: {
--   "card": "[redacted]"
-- }

-- Your own names: copy the list, add to the copy, give it to the logger.
local names = table.move(log.DEFAULT_REDACT, 1, #log.DEFAULT_REDACT, 1, {})
names[#names + 1] = "email"
local own = log.Logger({ sinks = { sink }, redact = names })
own:informational("signed up", { email = "ada@example.org", plan = "free" })
print(last_fields())
-- Prints: {
--   "email": "[redacted]",
--   "plan": "free"
-- }

-- Redaction looks at field names, never at the text of a message.
logger:error("login failed for hunter2")
print(json.decode(lines[#lines]).message)
-- Prints: login failed for hunter2
```

- **By name.** A logger given `redact = { "password", ... }` wraps the value of any field with one of these names in a
  secret before a sink sees it. The match ignores case, reaches 16 levels deep, and covers the fields and the context.
  In the first record, `password` and `Authorization` (nested in `headers`) are hidden, and `user` is not.
  The list `log.DEFAULT_REDACT` has the names that nearly every application needs: `password`, `passwd`, `secret`,
  `client_secret`, `token`, `access_token`, `refresh_token`, `id_token`, `api_key`, `apikey`, `x-api-key`,
  `private_key`, `authorization`, `proxy-authorization`, `cookie`, `set-cookie`, `session`, `sessionid`, `csrf`, `database_url`, `dsn` and `connection_string`.
  The logger the kernel builds from the configuration uses it. To add your own names, put them in the key
  `logging.redact` (variable `HECATE_LOGGING__REDACT`, comma separated): they are added to the list, which is never
  replaced. For a logger of your own, copy the list as the script does, because the list itself cannot be modified.
  A plain `Logger` without `redact` redacts nothing.
- **By wrapper.** `log.Secret(value)` marks one value that no sink renders, whatever its field is called. The secret
  of the configuration is one: `hecate.load_configuration` wraps with it, which is why the password of the previous
  page is safe in a record.
- **Never in free text.** The last print is the rule's limit. Redaction looks at **names**, and a secret written into
  a message (`"login failed for " .. password`) is printed as it is. So is a secret in the message of an error that
  you raise. Put values in named fields, or leave them out: `logger:warning("login failed", { user = id })`.

Two more places hold secrets by accident. A field nested in a plain table is redacted, but a field inside an object
with a metatable, such as `request.fields`, is not inspected: copy the few fields you need into a plain table. And the
path of a route such as `/users/{email}` is logged by the framework without its query string but **with** its path
parameters, so it writes the email address into every record of a failed request.
[Before going to production](before-going-to-production.md) lists these as items to check.

## 6. Keep the volume under control

A busy application writes a lot, and a slow sink slows the requests that wait for it. Two decorators address both.

`log.LimitedSink({ sink = ..., sample = 0.1, rate = 100 })` wraps a sink. `sample` keeps a fraction of the records and
`rate` forwards at most that many per second (a token bucket). Records at least as urgent as `exempt` (`warning` by
default) always pass, so you never lose a warning to the sampling. `dropped()` counts what was discarded.

`log.AsyncSink({ sink = ..., capacity = 1024 })` wraps a sink so that `write` only queues the record and never waits:
a computation of its own writes the queue to the target.

<!-- example: packages/log/examples/hecate.log.AsyncSink.lua -->
```lua
-- An asynchronous sink queues records and writes them from a drain
-- computation: logging never waits for the target. `close` flushes what is
-- queued and stops the drain computation.
local reactor = require("hecate.reactor")
local log = require("hecate.log")

reactor.run(function()
  local memory = log.MemorySink()
  local async = log.AsyncSink({ sink = memory, capacity = 128 })
  local logger = log.Logger({ sinks = { async } })

  logger:informational("first")
  logger:informational("second")
  local waiting = async:pending()
  async:close()
  print(("%d %d %d"):format(waiting, #memory:records(), async:dropped()))
end)
-- Prints: 2 2 0
```

Notice the three numbers: two records were waiting in the queue, two reached the target after `close()`, and none was
dropped. When the queue is full, the record is **dropped and counted**, never waited for: back-pressure is loss. Call
`close()` before the main computation ends, because a drain computation that is still waiting for records is a
deadlock to the reactor. The key `logging.async = true` wraps each sink the configuration builds in an `AsyncSink` for
you. Its limit is the one above: past 1024 queued records it drops silently, and the logger built from the
configuration gives you no access to the count.

## What you have now

The bookshelf writes records, not sentences: a constant message and named fields. The configuration chooses their
severity and where they go. Every record of a request carries the id of the request, bound once in a filter. Passwords
and tokens are hidden by name, secrets by wrapper, and you know the one thing redaction cannot do.

## Going further

- [Build an application with feature modules](build-an-application.md): the next page. The bookshelf grows a third
  feature, and the code is organised so that each feature has a place, a service and its own controller.
- [Before going to production](before-going-to-production.md): the logging items as a checklist: the severity, the
  sinks, the file permissions, what the framework records and what it does not.
- [Filters](../handle-real-traffic/filters.md): the chain of responsibility that `request_context` is part of, with
  authentication and CORS.
- [Configure an application](configure-an-application.md): the `logging.*` keys, and how the secret stays wrapped.
- [Test an application](../start/test-an-application.md): collect the records of a test in a `MemorySink` and assert on
  them, as the tests of the project do.
- Reference: [`hecate.log`](../../reference/log/index.md).

## Going deeper

### What the framework records

At `informational` and above the kernel records the listening address, the workers it starts and reloads and the
signals it receives (`notice`), an unhandled error of an action (`error`), a request the client caused (`warning`,
`request refused`), a failed TLS handshake (`warning`, with the address of the peer) and failures to accept a
connection. The record of an unhandled error holds the method, the path without its query, the class and code of the
error, its message and the traceback. While `errors.expose_details` is `false`, the causes of the error are named by
class and code only, never by their messages: a wrapped driver error cannot bring its text into the log.

### A logger without the configuration

`log.Logger(options)` takes `severity`, `sinks`, `name`, `context`, `context_provider`, `redact` and `clock`. The
`context_provider` replaces the default reader of the bound fields. A `clock` is a function that returns seconds since the
epoch; the default is `os.time`, whole seconds, and a fractional value gives milliseconds in the JSON lines. A sink
that raises never fails the caller: the logger counts it in `logger:failures()`.
