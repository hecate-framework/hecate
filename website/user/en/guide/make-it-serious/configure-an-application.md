---
description: Give the bookshelf a configuration that changes between your laptop and a server - declare the keys with schemas, write one file per environment, override a value with an environment variable, keep a password out of every log, and see which layer supplied each value.
order: 4
---

# Configure an application

*My bookshelf must behave differently on my laptop, in the tests and on a server, and it will need a database password. Where does this configuration live, and how do I keep the password safe?*

So far the bookshelf has no configuration. Every number is in the code: the default length of a list, the name of the shelf.
That works until the same code has to run in three places. On your laptop you want detailed errors. In production you
want none, and you want the log in a form a machine can read. And the day the shelf moves to a database, its password
must not be in the repository.

This page gives the bookshelf a **configuration**: a few keys of its own, one file per environment, a way to
override a value from outside the code, and a secret. The code is the project `examples/bookshelf-configured`, which
continues `examples/bookshelf-validated` of [Validate input with schemas](validate-with-schemas.md).

## 1. What a configuration is

A [configuration](../../reference/glossary.md#configuration) is the set of values a process is booted with: a tree of
keys such as `shelf.default_limit` or `database.port`. In hecate it has three properties, and each one removes a class
of surprises.

- It is **read once, at boot.** There is no way to change it in a running process. A change means a restart.
- It is **validated at boot.** The keys are declared with schemas, exactly as the inputs of a route are. A missing or
  invalid value stops the application before it serves a request, with a message that says which key is wrong, and
  not on the first request that happens to need it.
- It is **immutable.** Once loaded, a write to it raises an error, so no code can change a key behind another
  one's back.

The values come from several places, called [configuration layers](../../reference/glossary.md#configuration). Each
layer can set a key, and when two layers set the same key, the later layer wins.

```mermaid
flowchart TD
    A["1. defaults of the schema"] --> M["merge<br/>the later layer wins"]
    B["2. config/default.lua"] --> M
    C["3. the file of the environment"] --> M
    D["4. environment variables"] --> M
    E["5. secret files"] --> M
    M --> V{"valid for<br/>the schema?"}
    V -->|"yes"| F["immutable configuration"]
    V -->|"no"| X["the boot fails<br/>every problem is listed"]
```

The first three layers are in the repository and are reviewed with the code. The last two belong to the machine that
runs the application: this is where a password comes from. The rest of the page builds each layer for the bookshelf.

> [!NOTE] See more: the twelve-factor app
> Keeping what varies between deployments out of the code, and reading it from the environment, is the third factor of
> [The Twelve-Factor App](https://12factor.net/config). The layers above are that idea with a validation step added.
> The [specification](https://github.com/hecate-framework/hecate/blob/main/docs/architecture/configuration.md) lists
> the choices that the factor leaves open.

## 2. Declare the keys of the bookshelf

A key must be declared before it can be set. This is the configuration module of the bookshelf, `src/bookshelf/settings.lua`:

<!-- example: examples/bookshelf-configured/src/bookshelf/settings.lua -->
```lua
-- The settings of the application: the keys it declares, and how it loads
-- them. The framework declares its own keys (`logging`, `errors`, `server`,
-- ...) next to these.
local schema = require("hecate.schema")
local hecate = require("hecate")

local settings = {}

--- The defaults of the `shelf` section, in one place: the schema below uses
--- them, and so does an application built without a configuration.
settings.shelf_defaults = { name = "Bookshelf", default_limit = 20 }

--- The keys of the application, each a schema. A key with a default is
--- optional; a key without one is required, and the boot fails if no layer
--- gives it.
settings.properties = {
  shelf = schema.object({
    name = schema.default(schema.string({ min_length = 1, max_length = 40 }), settings.shelf_defaults.name),
    default_limit = schema.default(schema.integer({ minimum = 1, maximum = 100 }), settings.shelf_defaults.default_limit),
  }),
  database = schema.object({
    host = schema.default(schema.string(), "localhost"),
    port = schema.default(schema.integer({ minimum = 1, maximum = 65535 }), 5432),
    password = schema.string({ min_length = 1 }),
  }),
}

--- The keys whose values must never reach a log or a message.
settings.secrets = { "database.password" }

--- The options of `settings.load`: those of `hecate.config.load` that a caller
--- changes, the keys of the application being already set.
---@class bookshelf.configured.LoadOptions
---@field environment? string  the environment, instead of HECATE_ENV
---@field directory? string  the directory of the files, default `config`
---@field secrets_directory? string  where the platform mounts secret files
---@field getenv? fun(name: string): string?  reads one variable
---@field read_file? fun(path: string): string?, string?, boolean?  reads a file

--- Loads the configuration of the process. `options` are those of
--- `hecate.config.load` (`environment`, `directory`, `getenv`, ...): they
--- override what this function sets, which is how tests choose their own.
---@param options? bookshelf.configured.LoadOptions
---@return hecate.config.Configuration
function settings.load(options)
  ---@type hecate.config.LoadOptions
  local merged = { properties = settings.properties, secrets = settings.secrets }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.load_configuration(merged)
end

return settings
```

Read it from the top.

- `settings.properties` declares two sections, each a `schema.object`. The constructors are those of
  [Validate input with schemas](validate-with-schemas.md): `string`, `integer`, their bounds, and `default`.
- A key with `schema.default(inner, value)` is optional: when no layer sets it, it takes the value. This is layer 1.
  `shelf.default_limit` is an integer from 1 to 100, 20 unless set otherwise.
- A key **without** a default is required. `database.password` has none on purpose: no value is a better default
  than a wrong one, and an application that has no password must not start.
- `settings.secrets` lists the keys whose values are secret. Section 5 explains what that changes.
- `settings.load` calls `hecate.load_configuration`, the framework's loader, which wraps the secrets so that every
  logging sink recognises them. The options of the caller win: that is how the tests below choose their own
  environment.

Notice the six names that the application cannot use for its own sections: `logging`, `limits`, `errors`,
`requests`, `server` and `cors` are the **framework keys**, which every configuration declares. Section 7 lists them.

## 3. One file per environment

Layers 2 and 3 are files in `config/`. Each file returns a table, and the tables are merged key by key. The first
file holds what every environment shares:

<!-- example: examples/bookshelf-configured/config/default.lua -->
```lua
-- Settings that every environment shares. Environment files and variables
-- override them; nothing secret belongs here.
return {
  shelf = {
    name = "Bookshelf",
    default_limit = 20,
  },
  database = {
    host = "localhost",
    port = 5432,
  },
}
```

An **[environment](../../reference/glossary.md#configuration)** is the name of a deployment profile: `development` on
your laptop, `test` in the tests, `production` on the server. It selects the file `config/<environment>.lua`, which
overrides the defaults. For development:

<!-- example: examples/bookshelf-configured/config/development.lua -->
```lua
-- Configuration of the development environment
-- (`hecate serve --env development`): one process, details in the errors, a
-- verbose log, and a password that only works on this machine.
return {
  server = { workers = 1 },
  errors = { expose_details = true },
  logging = { severity = "debug" },
  database = { password = "development-only" },
}
```

This file uses three keys that the bookshelf did not declare: `server`, `errors` and `logging` are framework keys.
`errors.expose_details` is the switch that [Answer errors with problem details](map-domain-errors-to-problem-details.md)
told you to set in development only. Notice the password: a value that works on one laptop and nowhere else may be
committed. The test file is the same idea, with a password of its own (`test-only`) and no `logging` key.

For production the file holds only what differs from the defaults and is safe to publish:

<!-- example: examples/bookshelf-configured/config/production.lua -->
```lua
-- Configuration of the production environment. It holds what differs from
-- the defaults and is safe to commit: the log goes to a collector as JSON
-- lines. The database password is not here: it comes from the environment
-- variable HECATE_DATABASE__PASSWORD or from a secret file.
return {
  logging = { sinks = { "json_lines" } },
  database = { host = "db.internal" },
}
```

There is no password. The key is required, so a production process that is not given one by the machine will refuse to
start. That is the intended failure.

How does the application know its environment? It reads the variable `HECATE_ENV`. The command
`hecate serve --env development` sets it for the process it starts. When nothing sets it, the environment is
**`production`**: a process that is not told otherwise never runs with the development configuration. The name is a lower-case
word (letters, digits and `_`, starting with a letter), so it cannot point outside `config/`.

Three rules about the files, each one a trap avoided:

- A file is evaluated in an empty environment: it has no `require`, no `os`, no `io`. It describes data, and cannot
  compute a password from the machine. It also runs under a limit on the work it may do, which only a file that loops
  by mistake meets: see [A file that is heavy on purpose](#a-file-that-is-heavy-on-purpose).
- Tables merge key by key, but **an array is replaced, never merged**. If `default.lua` lists three allowed origins and
  `production.lua` lists one, production has one. Merging lists is a source of surprises nobody can read back.
- A layer cannot remove a key. To turn something off, declare a key that says so.

`default.lua` may be missing. `config/<environment>.lua` may be missing only when the environment was not named:
`--env prodction` (a typo) is an error, not a silent fall back to the defaults.

## 4. Override a value from outside: environment variables

Layer 4 is the process environment. It lets the machine change a value without touching a file, which is how a platform
(a container, a service manager) configures a program.

Every key has an **[environment variable](../../reference/glossary.md#configuration)** whose name is derived from its
path: the prefix `HECATE`, then the path in capitals, with **two underscores** between the segments.

- `shelf.default_limit` is `HECATE_SHELF__DEFAULT_LIMIT`;
- `database.password` is `HECATE_DATABASE__PASSWORD`;
- `server.grace_timeout` is `HECATE_SERVER__GRACE_TIMEOUT`.

The two underscores keep `max_depth` (one key, one underscore inside) apart from a section `max` with a key `depth`.
The text of the variable is converted with the **coercion** of the key's schema, as a query string is: `"5"` is an
integer, `"true"` a boolean, `"a,b"` an array (split at commas). A text that does not convert is an error that names
the variable.

Only the variables that the schema derives are read. A stray `HECATE_DATABSE__PORT` (a typo) is ignored, because the
environment of a process is shared with other programs and the framework cannot tell your typo from someone else's
variable. Typos in **files** are caught, as section 6 shows.

## 5. Keep the password out of every log

The key `database.password` is listed in `settings.secrets`. After the configuration is validated, the framework
replaces the value of each listed key with a **[secret object](../../reference/glossary.md#configuration)**. Printing
it, formatting it, logging it or putting it in an error message gives `[redacted]`. Only a call to `reveal()` gives the
value, so each leak has to be written on purpose.

A secret can come from any layer, but a file in the repository is the wrong place for a real one. Two sources are made
for it:

- the **environment variable** `HECATE_DATABASE__PASSWORD`. Simple, but a child process inherits the environment, and
  on Linux `/proc/<pid>/environ` shows it to anyone who may read that file;
- a **[secret file](../../reference/glossary.md#configuration)**: a file that holds the value of one secret key, as
  Docker and Kubernetes mount their secrets. The variable `HECATE_DATABASE__PASSWORD_FILE` names the file, or the option
  `secrets_directory` names the directory where the platform mounts them, and the file is named like the variable. A
  secret file wins over the environment variable. One trailing line end is removed from its content.

Prefer files. Call `reveal()` at the last moment, where the value is used (the driver, the signing function), and never
store the revealed value in a field of a record or an error.

## 6. See where each value comes from

The script `tour/layers.lua` of the project loads the production configuration and asks, for each key, which layer won.
It runs with an environment written in the script, so that its output is the same on every machine. Run it from the
project directory with `hecate run tour/layers.lua`.

<!-- example: examples/bookshelf-configured/tour/layers.lua -->
```lua
-- Where each setting of the bookshelf comes from, layer by layer. Run it from
-- the project directory: `hecate run tour/layers.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

--- Reads a file of the project: `config/production.lua` and the others.
local function read_file(path)
  local file, message = io.open(root .. "/" .. path, "rb")
  if not file then return nil, message, true end
  local text = file:read("a")
  file:close()
  return text
end

-- The environment of this run, written here so that the output does not
-- depend on your machine. A real process reads the real one.
local variables = {
  HECATE_ENV = "production",
  HECATE_DATABASE__PASSWORD = "s3cr3t",
  HECATE_SHELF__DEFAULT_LIMIT = "5",
}
local configuration = settings.load({
  getenv = function(name) return variables[name] end,
  read_file = read_file,
})
print(configuration:environment())
-- Prints: production

-- `get` reads a value by its dotted path, `source` says which layer won.
for _, path in ipairs({ "shelf.name", "shelf.default_limit", "database.host", "database.port", "errors.expose_details" }) do
  print(path, configuration:get(path), configuration:source(path))
  -- Prints: shelf.name	Bookshelf	config/default.lua
  -- shelf.default_limit	5	environment variable HECATE_SHELF__DEFAULT_LIMIT
  -- database.host	db.internal	config/production.lua
  -- database.port	5432	config/default.lua
  -- errors.expose_details	false	schema default
end

-- The password is a secret: printing it shows nothing, `reveal` gives it.
local password = configuration:get("database.password")
print(password, configuration:source("database.password"))
-- Prints: [redacted]	environment variable HECATE_DATABASE__PASSWORD
print(password:reveal())
-- Prints: s3cr3t

-- `describe` is the text to log at boot: one line per key, secrets hidden,
-- each with its source in parentheses (cut here to fit the page).
for line in configuration:describe():gmatch("[^\n]+") do
  if line:find("^database") then print((line:gsub(" %(.*$", ""))) end
  -- Prints: database.host = "db.internal"
  -- database.password = [redacted]
  -- database.port = 5432
end

-- The name of the variable of a key is derived from its path.
print(config.variable_name("HECATE", { "database", "password" }))
-- Prints: HECATE_DATABASE__PASSWORD

-- A secret file, as a container platform mounts it, wins over the variable.
local mounted = settings.load({
  getenv = function(name)
    return ({
      HECATE_ENV = "production",
      HECATE_DATABASE__PASSWORD = "from-the-environment",
    })[name]
  end,
  secrets_directory = "/run/secrets",
  read_file = function(path)
    if path == "/run/secrets/HECATE_DATABASE__PASSWORD" then return "from-a-file\n" end
    return read_file(path)
  end,
})
print(mounted:get("database.password"):reveal(), mounted:source("database.password"))
-- Prints: from-a-file	secret file /run/secrets/HECATE_DATABASE__PASSWORD

-- Without a password in any layer, the boot fails, and says where to set it.
local ok, failure = pcall(settings.load --[[@as function]], {
  getenv = function(name) return name == "HECATE_ENV" and "production" or nil end,
  read_file = read_file,
})
print(ok, failure.context.violations[1].path, failure.context.violations[1].code)
-- Prints: false	database.password	required

-- Every problem is reported at once, not only the first: a text that is not
-- a port, a key nobody declared, a missing secret.
local files = {
  ["config/default.lua"] = "return { shelf = {}, database = {} }",
  ["config/production.lua"] = "return { databse = { host = 'x' } }",
}
local _, bad = pcall(settings.load --[[@as function]], {
  getenv = function(name)
    return ({ HECATE_ENV = "production", HECATE_DATABASE__PORT = "eighty" })[name]
  end,
  read_file = function(path)
    if files[path] then return files[path] end
    return nil, "no such file", true
  end,
})
for _, violation in ipairs(bad.context.violations) do
  print(violation.path, violation.code, violation.source)
  -- Prints: database.password	required	-
  -- database.port	coercion	environment variable HECATE_DATABASE__PORT
  -- databse	additional_properties	config/production.lua
end
```

(The script replaces two functions, `getenv` and `read_file`, with ones of its own. They are options of the loader for
exactly this: tests and embedding. By default the loader reads the real environment and the real files.)

Read the output in order. The environment is `production`, taken from the variable. Then one line per key, with the
winner: the name comes from `config/default.lua`, the host from `config/production.lua`, the limit of 5 from the
variable (the strongest layer here), and `errors.expose_details` from the default of its schema, `false`, because no
file and no variable touched it. This is the safe value, and nobody wrote it down.

Then the password. Printing it gives `[redacted]`, `source` says it came from the variable, and `reveal()` gives the
value. The `describe()` text is what an application logs at boot to record what it runs with: one line per key, each
with its source, and the password hidden.

The last three prints are failures, which is what the validation is for. A key with no value in any layer is a
`required` violation. And when several things are wrong, one error lists **all** of them: the password, the port that
reads `eighty`, and the key `databse` that a file declares by mistake. Each entry has the dotted `path`, a stable
`code`, and the `source` that supplied the wrong value (`-` when no layer did). The text of the error is a ready-made
report that ends each missing key with the way out, for example:

```text
config.load: invalid configuration (1 problem, environment production)
  database.password: the property is required [required] (-); set it in config/default.lua or config/production.lua, or with the environment variable HECATE_DATABASE__PASSWORD (or name a secret file in HECATE_DATABASE__PASSWORD_FILE)
```

An error never quotes a value, so even a wrong secret is not leaked by the message that complains about it.

## 7. Let the application use its configuration

Loading the configuration does nothing by itself. You pass it to the application, in `main.lua`:

<!-- example: examples/bookshelf-configured/main.lua -->
```lua
-- Starts the application: `hecate serve`, or `lua main.lua` from this
-- directory (port from PORT, default 8080). The environment comes from
-- `hecate serve --env <name>` or the variable HECATE_ENV; without either it
-- is `production`, which needs the database password from its own source.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

local configuration = settings.load()
local port = tonumber(os.getenv("PORT") or "") or 8080
local app = bookshelf.application({ configuration = configuration, server = { host = "127.0.0.1", port = port } })
reactor.run(function() app:serve() end)
```

Two things happen with `configuration = configuration`. First, the application reads its own keys from it: the
bookshelf gives `shelf.name` and `shelf.default_limit` to its routes. Second, the **framework keys** switch the
framework's own behaviour on, without a line of code:

- `errors.expose_details` (`false`) adds the cause to a generic `500` and the messages to a `422`: for development and
  test only. If it is `true` in `production`, the application logs the warning `expose_details_in_production` at start.
- `requests.inputs` (`strict`) refuses a request that carries a parameter the route did not declare. `lax` ignores it.
- `logging.severity` (`informational`), `logging.severities`, `logging.sinks` (`console`), `logging.file.path`,
  `logging.async` (`false`) and `logging.redact` build the logger. [Log structured records](log-structured-records.md)
  explains each.
- `limits.max_depth` (1000) bounds the nesting that `hecate.json` and `hecate.schema` accept. A project can lower it,
  never raise it.
- `server.workers` (`auto`), `server.strategy` (`auto`) and `server.grace_timeout` (30 seconds) shape how the process
  serves and stops. Keep the grace period shorter than the stop timeout of the platform.
- `cors.*` configures the CORS filter, off by default.

The validation of the responses follows the environment too: in `development` and `test` the application checks every
response against its schema, in `production` it does not. An explicit option of `Application` wins over its key.

The script `tour/behaviour.lua` shows the effect on the bookshelf. It boots the same code twice, with two keys
changed by variables.

<!-- example: examples/bookshelf-configured/tour/behaviour.lua -->
```lua
-- The same application, configured two ways. Run it from the project
-- directory: `hecate run tour/behaviour.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- Logging is the subject of the next page: keep the records of this tour
-- in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

--- Boots the application on the `test` environment, with some variables of
--- the environment replaced, and a client on it.
local function boot(variables)
  variables.HECATE_ENV = "test"
  local configuration = settings.load({
    directory = root .. "/config",
    getenv = function(name) return variables[name] end,
  })
  local options = bookshelf.options({ configuration = configuration, logger = quiet })
  return test.boot(options)
end

--- Adds two books, then asks for the list without a `limit`.
local function list_two(client)
  client:post("/authors", { json = { name = "Frank Herbert" } })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  client:post("/books", {
    json = { title = "Dune Messiah", isbn = "9780441172696", author_id = 1 },
  })
  return client:get("/books"):read_json()
end

reactor.run(function()
  -- The defaults: the name of the shelf and a `limit` of 20.
  local client = boot({})
  print(json.encode(client:get("/health"):read_json(), { canonical = true }))
  -- Prints: {"shelf":"Bookshelf","status":"ok"}
  print(#list_two(client))
  -- Prints: 2

  -- The same code, with two settings changed by variables of the
  -- environment: nothing in the source changed.
  local other = boot({
    HECATE_SHELF__NAME = "Town library",
    HECATE_SHELF__DEFAULT_LIMIT = "1",
  })
  print(json.encode(other:get("/health"):read_json(), { canonical = true }))
  -- Prints: {"shelf":"Town library","status":"ok"}
  print(#list_two(other))
  -- Prints: 1

  -- The client can still ask for more: `limit` is only a default.
  print(#other:get("/books?limit=2"):read_json())
  -- Prints: 2
end)
```

Notice that the health check names the shelf from the configuration, and that two books are added each time but the
second application lists one: its default `limit` is 1. A client that asks for `?limit=2` still gets both, because the
key is only the default. The `books.lua` route module of the project takes the number as an argument to build the
filter of the list; [Build an application with feature modules](build-an-application.md) shows the cleaner way, a
section of the configuration given to a controller as a service.

> [!NOTE] See more: the tests
> The tests of the project load the `test` environment the same way, with `getenv` replaced, and check that an invalid
> limit fails the load and that a secret file gives the password.
> [Test an application](../start/test-an-application.md) shows `test.boot`, which the two scripts above use.

## What you have now

The bookshelf has a configuration of its own, declared with schemas, with one file per environment. The machine can override
any value with a variable and supply the password by a variable or a secret file. A wrong or missing value stops the
boot with a report of every problem. And you can ask any value where it came from.

## Going further

- [Log structured records](log-structured-records.md): the next page. The `logging.*` keys build a logger, and this page
  left them as names. It shows what a record holds, how to tag the records of a request and how to hide secrets.
- [Build an application with feature modules](build-an-application.md): where a key should live when the
  application has many features, and how a controller receives one.
- [Before going to production](before-going-to-production.md): the keys that must not be what the development
  environment has, as a checklist, with a script that checks the production configuration.
- [Answer errors with problem details](map-domain-errors-to-problem-details.md): what `errors.expose_details` changes in
  an answer, and why it stays off in production.
- [Configuration keys](../../reference/configuration-keys.md): every framework key, its type and its default.
- [Run with Docker Compose](../ship-it/run-with-docker-compose.md): secret files and variables as a container platform
  supplies them.

## Going deeper

### The values of a configuration

`configuration:get(path)` returns a typed value by its dotted path, and validates the path: a path that the schema does
not declare raises an `ArgumentError`, so a typo in a key is not a silent `nil`. A section is returned as a frozen
`Section`, and an array as a frozen `List`. `configuration:values()` returns the root section, to read by field.
`configuration:environment()` returns the environment, `configuration:secrets()` the dotted paths of the secrets,
sorted, and `configuration:schema()` the JSON Schema 2020-12 of every declared key, which documentation tools read. A
secret key carries `writeOnly = true` in it, and keeps its default: a tool that documents it must not print the
default.

### A section with every key defaulted is still required

`shelf = schema.object({ ... })` with a default on every key is itself required: if no layer mentions `shelf`, the
load reports `shelf` as missing. The bookshelf avoids the question by naming the section in `config/default.lua`.

### Two loaders

`hecate.load_configuration` (also `kernel.load_configuration`) is `config.load` with `hecate.log.Secret` as the wrapper
and the reactor's reader of the environment. Prefer it in an application. `config.load` alone wraps with
`hecate.log.Secret` only when `hecate.log` is already loaded, and otherwise with a class of its own that still prints
`[redacted]` but that a logging sink does not recognise as a secret. On Windows the reactor's reader returns
non-ASCII values as UTF-8 whatever the code page.

### Collisions, prefixes and secret files in detail

Two keys whose derived variable names collide are an error at load, and so are a key named like `<PREFIX>_ENV` and a
secret whose `<NAME>_FILE` collides with another key. The prefix is the option `env_prefix` (capitals, digits and
`_`). A variable that is set but empty **is set**: it is the empty string for a string key, and a coercion error for
any other type. The members of a map and the items of an array cannot be named by a variable, so a map or an array of
objects is configured by files only. The path of a secret file named by `<NAME>_FILE` that cannot be read is an error,
never ignored, while a missing file in `secrets_directory` is simply no secret. A secret file is read whole, with no
size limit and no check of its permissions: the path is the operator's.

### A file that is heavy on purpose

A configuration file runs under a limit, so that a mistake such as `while true do end` stops the boot instead of hanging
it. The limit is on the **instructions** the file runs (1,000,000 by default) and on the **growth of memory** while it
runs (16 MiB by default). A file of a few hundred lines needs a few thousand instructions, so a normal file never meets
the limit. A file that does is stopped, and the boot fails with the limit in force and the way to change it:

```text
config.load: config/production.lua: raised an error: instruction limit (instructions = 1000000; if this file is heavy on purpose, raise it with the option `evaluation_limits` of `config.load`)
```

If the file really is heavy, say a long table that it builds with a loop, raise the limit where the application loads its
configuration, in the call to `hecate.load_configuration` (or to `config.load`):

```lua
local configuration = hecate.load_configuration({
  properties = settings.properties,
  evaluation_limits = { instructions = 20000000, kilobytes = 64 * 1024 },
})
```

Both keys are optional, and each takes a positive integer. A key that you leave out keeps its default. A value that is
not a positive integer, or a key that is not one of the two, is refused when the function is called.

Two things to keep in mind. The memory figure is the growth of the whole Lua heap while the file runs, garbage that is not
yet collected included, so a file close to the limit may pass on one boot and fail on another: leave a wide margin. And the
limit protects against mistakes, not against a hostile file: a single call into C that allocates a lot, such as
`("x"):rep(1e10)`, cannot be interrupted.
