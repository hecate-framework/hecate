---
description: Give the bookshelf's contract to the people and tools that call it - the OpenAPI 3.1 document built from your routes, exported from the command line or from code, served by the application in development, linted for mistakes and compared with an older version to catch a breaking change.
order: 7
---

# Serve and export the contract

*Other people will call my bookshelf: a mobile team, a partner, a script. How do I give them an exact description of what it accepts and what it answers, and make sure I do not break it by accident?*

You have already written that description. Every route of the bookshelf declares its name, the schemas of its inputs, the
schemas of its answers and the problems it may return. This page shows that these declarations **are** the
**contract** of the API (the machine-readable description of every route, with its inputs and outputs), in a standard
format, with no second file to keep up to date. You publish it, you check it, and you compare it with the previous version before you release. The code is the
project `examples/bookshelf-structured` of [Build an application with feature modules](build-an-application.md).

## 1. One declaration, many readers

The contract is an **OpenAPI 3.1** document: a JSON file that describes every path, every method, every input and every
answer of an HTTP API. OpenAPI is a standard, so the tools that read it are not yours: client generators, documentation
viewers, API gateways, test tools. The document is built from the route table of the application, by the package
`hecate.openapi`.

```mermaid
flowchart TD
    R["your routes<br/>name, schemas, problems"] --> D["OpenAPI 3.1 document<br/>built from the route table"]
    D --> E["exported<br/>openapi.json in git"]
    D --> S["served<br/>GET /openapi.json"]
    E --> L["lint<br/>is it complete?"]
    E --> F["diff<br/>did I break a client?"]
    S --> V["viewers and generators"]
    E --> V
```

Because the document is computed from the same schemas that validate the requests, the two cannot disagree. If you
change a bound in a schema, the server and the contract change together. If a route declares that it may answer `409`,
the contract says so, and a client generated from it knows to handle a `409`.

> [!NOTE] See more: why one source
> [Schemas and contracts](../discover/schemas-and-contracts.md) explains the idea: a schema is a value that the
> framework can run, convert with and publish, and what the translation to JSON Schema cannot express.

## 2. What the contract needs from you

Almost everything is already in the routes. Three habits make the document good.

- **Name every route.** The `name` of a route is mandatory. It becomes the `operationId` of the operation, the stable
  identifier that a client generator turns into a function name. `books.create` is a better method name than a
  generated `postBooks`.
- **Say what each route does.** A `summary` is one line for people. A route without a `summary` or a `description`
  gets a warning from the lint.
- **Declare what it answers.** List every status in `responses`: the schema of a success, and a problem class for each
  error. A route that declares nothing is reported as an error. (The `200` of an action that declares nothing is not
  enough: a contract has to say what the client will receive.)

You can also group the operations with `tags`, as the controllers of the project do (`books`, `authors`,
`statistics`, `operations`). Viewers show one section per tag.

## 3. Export it

The contract of a booted application is a JSON text, and `Application:contract(pretty?)` returns it. The text is
**canonical**: the members come in a fixed order (RFC 8785), so two equal contracts are equal bytes and a diff of two
exports shows only real changes. Calling it before `boot` raises an error, and so does calling it for an application
that has no `openapi` option.

The script `tour/contract.lua` exports the contract of the bookshelf and reads it as a client would. Run it from the
project directory with `hecate run tour/contract.lua`.

<!-- example: examples/bookshelf-structured/tour/contract.lua -->
```lua
-- The contract of the bookshelf: export it and serve it. Run it from the
-- project directory: `hecate run tour/contract.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- Logging is another page: keep the records of this tour in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

--- Boots the bookshelf on an environment, with the `openapi` option.
local function boot(environment)
  local variables = { HECATE_ENV = environment, HECATE_DATABASE__PASSWORD = "x" }
  local configuration = settings.load({
    directory = root .. "/config",
    getenv = function(name) return variables[name] end,
  })
  return test.boot(bookshelf.options({
    configuration = configuration,
    logger = quiet,
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }))
end

reactor.run(function()
  -- Export: the document of the booted application, as JSON text.
  local _, app = boot("development")
  local contract = json.decode(app:contract())
  print(contract.openapi, contract.info.title, contract.info.version)
  -- Prints: 3.1.0	bookshelf	0.1.0

  local operations = {}
  for path, item in pairs(contract.paths) do
    for method, operation in pairs(item) do
      operations[#operations + 1] = ("%s %s  %s"):format(method:upper(), path, operation.operationId)
    end
  end
  table.sort(operations)
  print(table.concat(operations, "\n"))
  -- Prints: GET /authors  authors.list
  -- GET /books  books.list
  -- GET /books/{id}  books.show
  -- GET /health  health.check
  -- GET /statistics  statistics.show
  -- POST /authors  authors.create
  -- POST /books  books.create

  -- What a client reads about one operation: what it must send, what it may
  -- get back, and under which tag it is listed.
  local create = contract.paths["/books"].post
  local body = create.requestBody.content["application/json"].schema
  print(table.concat(body.required, " "), create.tags[1])
  -- Prints: author_id isbn title	books
  local statuses = {}
  for status in pairs(create.responses) do statuses[#statuses + 1] = status end
  table.sort(statuses)
  print(table.concat(statuses, " "))
  -- Prints: 201 409 422
  print(create.responses["409"].content["application/problem+json"].schema["$ref"])
  -- Prints: #/components/schemas/ProblemDetails

  -- Serve: the development environment answers GET /openapi.json, and the
  -- production environment does not.
  local development = boot("development")
  local served = development:get("/openapi.json")
  print(served.status, served.fields:get("Content-Type"))
  -- Prints: 200	application/json
  local production = boot("production")
  print(production:get("/openapi.json").status)
  -- Prints: 404
end)
```

Read the prints in order. The first line is the header of the document: the OpenAPI version, and the `title` and
`version` that you gave in the `openapi` option (`info` is required). The next block is the list of operations. Every
route of the three feature modules is there, each with the `operationId` that its `name` gave. The health check and the
statistics appear as well, because a contract describes the whole API.

Then one operation in detail, `POST /books`. The body must contain `author_id`, `isbn` and `title` (the `year` is
optional: a client may omit it), and the operation is listed under the tag `books`. The statuses are `201`, `409` and
`422`, exactly the ones that the route declared, and the `409` has the media type `application/problem+json` and
refers to a shared schema, `ProblemDetails`, defined once in the document. A generated client can type that error.

To write the same document from the command line, you need nothing but the manifest. The `contract` section of
`hecate.project.lua` gives the title and the version, and the command builds your application and writes the document:

```sh
hecate contract export --output openapi.json --pretty
```

The command loads the module of the project and calls its `application(options)` function **with no configuration**, only
the `openapi` option, then boots it and writes the result. This is why the bookshelf's `application` falls back to the
default settings without a configuration: a contract needs no database password, and an export in CI should not have
one. Commit the file: it is the contract of the version you release, and the next section's comparison needs it.

## 4. Serve it

An application can answer with its own contract. Pass the `openapi` option to the application, as `main.lua` of the
project does:

```lua
local app = bookshelf.application({
  configuration = configuration,
  openapi = { info = { title = "bookshelf", version = "0.1.0" } },
})
```

The document is then served by `GET /openapi.json`. Four details matter:

- **Where.** By default **only in the `development` environment** of the configuration. In every other environment, and
  when there is no configuration, the route is not there: the last print of the script is a `404`. This is the safe
  default, because a contract tells an attacker which routes exist. Set `enabled = true` to serve it in production on
  purpose, and `false` to turn it off in development.
- **Which route.** `path` (default `/openapi.json`) and `name` (default `openapi`) move it. The route is not part of
  the document it serves.
- **When it is built.** At the first request, then kept. A document that cannot be built answers a generic `500`, logged.
- **What it holds.** Besides `info`, the option takes `servers` (the URLs of the deployments), `tags` (the list of tags
  with a description each), `external_docs` and `pretty` (an indented document). A listed tag that no operation uses
  gets a warning from the lint.

A viewer such as Swagger UI is your own wiring: point it at this URL. The generated reference of your own code is a
different thing: [Document your project](../handle-real-traffic/document-your-project.md) covers it.

## 5. Check it: the lint

A contract can be complete or only present. `openapi.lint(document)` checks a decoded document against the rules of a
good contract and returns the **findings**, sorted by path and rule. The command-line form is
`hecate contract lint openapi.json`: it prints one line per finding and **exits with `1` when there is an error**, so
you can run it in CI. Warnings do not fail it.

- The **errors** are `operation-id-missing` (an operation without a name), `response-description-missing` and
  `response-undocumented` (a route that declares no response).
- The **warnings** are `description-missing` (no summary or description), `example-missing` (a response or a request
  body with no example) and `tag-unused` (a listed tag that no operation uses).

The script `tour/contract_check.lua` lints the bookshelf, then a route that forgot to declare its answers. It also
compares two versions, which is the next section. Run it with `hecate run tour/contract_check.lua`.

<!-- example: examples/bookshelf-structured/tour/contract_check.lua -->
```lua
-- Check the contract of the bookshelf: lint it and compare two versions. Run
-- it from the project directory: `hecate run tour/contract_check.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local openapi = require("hecate.openapi")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local hecate = require("hecate")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- Logging is another page: keep the records of this tour in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

--- Boots the bookshelf on an environment, with the `openapi` option.
local function boot(environment)
  local variables = { HECATE_ENV = environment, HECATE_DATABASE__PASSWORD = "x" }
  local configuration = settings.load({
    directory = root .. "/config",
    getenv = function(name) return variables[name] end,
  })
  return test.boot(bookshelf.options({
    configuration = configuration,
    logger = quiet,
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }))
end

reactor.run(function()
  local _, app = boot("development")
  local contract = json.decode(app:contract())

  -- Lint: the contract of the bookshelf has no error. The warnings say that
  -- no response carries an example.
  local errors, warnings = 0, 0
  for _, finding in ipairs(openapi.lint(contract)) do
    if finding.severity == "error" then errors = errors + 1 else warnings = warnings + 1 end
  end
  print(errors, warnings)
  -- Prints: 0	9

  -- A route that declares no response is an error of the contract.
  local draft = hecate.routes("draft")
  draft:get("/draft", { name = "draft.show", action = function() return {} end })
  local unfinished = hecate.Application({
    routes = { draft },
    openapi = { info = { title = "draft", version = "0" } },
  })
  unfinished:boot()
  for _, finding in ipairs(openapi.lint(json.decode(unfinished:contract()))) do
    print(finding.severity, finding.rule, finding.path)
    -- Prints: warning	description-missing	GET /draft
    -- error	response-undocumented	GET /draft
  end

  -- Diff: make `year` required in a copy of the contract. An existing client
  -- that does not send it would now be refused: the change is breaking.
  local later = json.decode(app:contract())
  local later_body = later.paths["/books"].post.requestBody.content["application/json"].schema
  later_body.required[#later_body.required + 1] = "year"
  for _, change in ipairs(openapi.diff(contract, later)) do
    print(change.breaking, change.kind, change.path)
    -- Prints: true	required_added	POST /books requestBody/application/json
  end
end)
```

The first print says the bookshelf's contract has **0 errors and 9 warnings**. The nine are the same warning, for the
nine places (seven responses and two request bodies) that carry no example. They are the invitation to add an `example` to a
schema, not a defect.

The second block lints a draft route that was declared with a `name` and an action and nothing else. Notice the two
findings, in order: a warning, the route has no `summary` or `description`, and an **error**, `response-undocumented`:
a client cannot know what this route answers. That error is what makes `hecate contract lint` exit with `1`.

## 6. Compare: did I break a client?

You know when a change is breaking by reading the contract, and you will miss one. `openapi.diff(old, new)` lists the
changes between two documents and marks each one as breaking or not, with the rule that a client written against the
old contract must still work. A new optional property is not breaking. A new **required** property in a request is: the
old client does not send it. Removing a property that a response promised is breaking, tightening a bound of an input is
breaking, and reworded documentation is not.

The last block of the script does the second case. It copies the contract and adds `year` to the required properties of
`POST /books`. The diff reports one change, of kind `required_added`, at the request body of `POST /books`, and it is
**breaking**. In a real project you do not edit documents. You change a schema, and the command compares the contract
committed on another git ref with the application as it is now:

```sh
hecate contract diff main
```

It prints one line per change, marks `BREAKING` ones, and exits with `1` when any is breaking. Run it on every pull
request: a change that would surprise your clients is then caught by a machine, before the review.
`hecate generate workflow contract` writes the workflow that does it.

## 7. The limits to know

- A wildcard segment of a route, `{rest...}`, is documented as the path parameter `{rest}`: OpenAPI has no wildcard
  segment, so the document does not say that the parameter spans several segments.
- A request body is required unless the route sets `content_optional = true`.
- The contract is the **declared** one. It cannot say what an action does beyond its schemas, and a route that raises a
  problem it did not list answers it all the same (the document would then be incomplete). Declare what you raise.

## What you have now

The routes of the bookshelf are a contract that you can export, serve in development, lint and compare. A missing
declaration is caught by the lint, and a breaking change by the diff, before a client sees either.

## Going further

- [Before going to production](before-going-to-production.md): the checklist that closes this part. It decides, among
  other things, whether the contract is served in production.
- [Validate input with schemas](validate-with-schemas.md): how a Lua pattern becomes the regular expression of the
  contract, and the keywords that cannot be translated.
- [Answer errors with problem details](map-domain-errors-to-problem-details.md): the problems a route declares, which
  become the error answers of the contract.
- [Route requests](../handle-real-traffic/route-requests.md): the route table the contract is built from.
- [Document your project](../handle-real-traffic/document-your-project.md): the documentation of your code and of the
  HTTP API, side by side.
- [Render the contract with Docker Compose](../ship-it/render-the-contract-with-docker-compose.md): a viewer for the
  served document, in a container.
- [Everyday commands](../start/create-and-run-a-project.md): `hecate contract export`, `lint` and `diff` among the
  other commands of a project.
