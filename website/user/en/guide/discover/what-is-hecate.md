---
description: What hecate is and the need it answers - one declaration of a route and its schemas that gives validation, error answers and the OpenAPI contract - what it contains, what it is not, who it is for and what works today.
order: 1
---

# What is hecate?

*What is this framework, and what need does it answer?*

hecate is a framework for building web APIs in Lua. You declare each route of your API once, with the shape of what
it receives and what it answers. hecate then checks every request against that declaration and writes the API
contract for you.

```mermaid
flowchart TD
    D["You declare<br/>a route + its schemas"] --> V["Validation of<br/>every request"]
    D --> E["Error answers<br/>(problem details)"]
    D --> C["OpenAPI contract<br/>(a JSON document)"]
    D --> T["Checks of your tests<br/>(planned)"]
```

The rest of this page explains the need behind that picture, shows it in one short file, and says honestly what
exists today.

## The need: the same facts, written in many places

Take a small API that manages a bookshelf: books, authors, a few routes. Sooner or later, the same facts about
`POST /books` are written down in several places:

- in the code that routes the request (`POST /books` goes to this function);
- in the code that checks the input (a title is a non-empty text, a year is a whole number);
- in the code that builds the error answers (what the client sees when the title is missing);
- in the documentation (a page, or a file, that tells the clients what to send);
- in the tests (that send a request and look at the answer).

Each place is a copy. When a rule changes, five copies must change. One is forgotten. The documentation says the year
is optional, the code refuses a book without a year, and the client developer finds out in production.

This is called drift: the descriptions of the API slowly stop agreeing with the API. It is the most common source of
bugs at the border of a service, the place where untrusted data comes in.

## The idea: declare once, derive the rest

hecate removes the copies. A route and its [schemas](../../reference/glossary.md#types-and-validation) are declared
once. A schema is the description of a type of data: "an object with a `title`, a non-empty text, and a `year`, a whole
number". In hecate a schema is an ordinary Lua value, so the framework can read it at run time.

Everything else is derived from that single declaration:

- the **validation** of the path, the query string, the header fields and the body of each request;
- the **error answer** when the input is wrong, as a standard JSON document;
- the **contract**, an [OpenAPI](https://spec.openapis.org/oas/v3.1.0) 3.1 document that tells any client what the API
  accepts and returns;
- the **check of the answers** the server gives, in development and test, so a response that breaks the contract is
  caught before a client sees it.

The declaration is the single source of truth. There is no second description that can drift, because there is no
second description.

This is what *contract-first* means here. The contract is not written after the code, as documentation. It is the
declaration the code is run from.

## See it in one file

This is a complete application with one route. It receives a book, refuses a wrong one, answers with the book it
stored, and then reads back its own contract. The requests are sent in the same process, so the file runs as it is.

<!-- example: packages/hecate/examples/hecate.declare_a_route.lua -->
```lua
-- One declaration of a route and its schemas: the framework refuses wrong
-- input, answers with a problem, and writes the OpenAPI contract.
local hecate = require("hecate")
local schema = require("hecate.schema")
local http = require("hecate.http")
local json = require("hecate.json")

local Book = schema.object({
  title = schema.string({ min_length = 1 }),
  year = schema.integer({ minimum = 0 }),
})

local books = hecate.routes("books")
books:post("/books", {
  name = "book.create",
  summary = "Adds a book",
  content = { ["application/json"] = Book },
  responses = { [201] = Book, [422] = hecate.problem.UnprocessableContent },
  action = function(request) return hecate.respond(201, request.content) end,
})

local app = hecate.Application({
  routes = { books },
  openapi = { info = { title = "Bookshelf", version = "1.0.0" } },
})
local serve = app:boot()

-- Asks the application in-process, as a client would over the network.
local function post(content)
  local fields = http.Fields()
  fields:add("content-type", "application/json")
  local response = serve(http.Request({
    method = "POST", target = "/books", fields = fields, content = content,
  }))
  return response.status, json.decode(response.content --[[@as string]])
end

local status, body = post('{"title": "Dune", "year": 1965}')
print(status, body.title, body.year)
-- Prints: 201	Dune	1965

status, body = post('{"title": "", "year": "x"}')
print(status, body.title)
-- Prints: 422	Unprocessable Content
for _, violation in ipairs(body.errors) do
  print(violation.pointer, violation.code)
end
-- Prints: /title	min_length
-- /year	type

-- The contract is derived from the same declaration.
local contract = json.decode(app:contract())
local operation = contract.paths["/books"].post
print(contract.openapi, operation.operationId)
-- Prints: 3.1.0	book.create
print(operation.requestBody.content["application/json"].schema.required[1])
-- Prints: title
```

Read the declaration first, up to `app:boot()`. `Book` is the schema. The call `books:post` declares the route: its
method and path, what the body must be (`content`), and the answers it can give (`responses`). The `action` is the
only code you write for the behaviour, and it receives a request whose content has already been checked.

Then read what is printed. The first request is correct and gets `201`. The second one has an empty title and a year
that is not a number. On the wire, its answer is this document:

```json
{
  "type": "about:blank",
  "title": "Unprocessable Content",
  "status": 422,
  "detail": "The request content does not conform to the contract.",
  "errors": [
    { "code": "min_length", "pointer": "/title", "source": "content" },
    { "code": "type", "pointer": "/year", "source": "content" }
  ]
}
```

Notice three things. The action was not called for the second request: it was refused before. Both mistakes are
reported at once, each with a `pointer` that says where it is in the body (`/title`, `/year`) and a `code` that says
what is wrong. And the answer has a fixed, standard shape that a client can read without knowing your API.

You did not write the checks, the error answer or the contract. The contract is a JSON document that hecate can serve
or export. For this route it says that `POST /books` takes a `Book` and answers `201` with a `Book`, or `422` with a
problem:

```mermaid
flowchart TD
    R["Route<br/>POST /books"] --> Q["requestBody<br/>Book"]
    R --> A["201<br/>Book"]
    R --> P["422<br/>problem details"]
```

The picture is a simplification of the document. The last lines of the file read the real one: its version, the
name of the operation and the properties it requires. Change `minimum = 0` to `minimum = 1000` and the validation and
the contract change together.

> [!NOTE] What this file leaves out
> It does not start a server: that is the work of the next part, [Create your first project](../start/your-first-project.md).

## What the ecosystem contains

hecate is one project made of many small packages that are meant to be used together. They share one way of
declaring classes, one way of reporting errors, one way of configuring and logging, and one vocabulary. Here they are
by purpose.

- **Run many things at once.** A runtime built on libuv (the library under Node.js) that lets one process serve
  thousands of connections, while your code reads like ordinary sequential code. Packages `reactor` and `net`.
- **Speak HTTP.** An HTTP/1.1 server and client, with limits that protect the server, and TLS. Package `http`, and
  `net` for TLS.
- **Route requests.** Routes are data, compiled into a router. Package `router`.
- **Describe and check data.** Schemas, validation, JSON encoding and decoding. Packages `schema` and `json`.
- **Structure an application.** Configuration, logging, a container that builds your services, filters around your
  actions, and the kernel that ties all of this to the request. Packages `config`, `log`, `container` and `kernel`.
- **Keep data.** A query builder, SQL drivers with a connection pool and transactions, a Redis client, an
  object-relational mapper and migrations. Packages `query`, `sql`, `postgresql`, `mysql`, `sqlite`, `redis`, `orm`
  and `migration`, which your project declares as it needs them (release 0.2.0).
- **Publish the contract.** The OpenAPI 3.1 document, with a lint and a comparison of two contracts. Package `openapi`.
- **Test and document.** A test framework with test cases and fakes, and a generator that builds the documentation
  site of a project, this one included. Packages `test` and `doc`.
- **Work from the command line.** The `hecate` executable creates, runs and tests a project. Package `cli`.

You install one thing, `hecate`. You do not choose a router, a validator and a server from different authors and
glue them together.

## What is true today

hecate is young. Here is what exists now, and what is only planned.

**Implemented, in alpha:** the runtime, the network layer, JSON, logging, HTTP, the router, schemas, configuration,
the container, the kernel, the OpenAPI document with its lint, the test framework, the documentation generator, and
data access: a query builder, SQL drivers for PostgreSQL, MySQL, MariaDB and SQLite, a Redis client, an
object-relational mapper and migrations. Data access arrives with release 0.2.0. The command-line tool creates, runs
and tests projects, exports and lints the contract, and runs migrations.

**Written, not in a release yet:** `hecate.security`, with [bearer tokens](../handle-real-traffic/use-bearer-tokens.md),
[sessions](../handle-real-traffic/use-sessions.md), [authorisation](../handle-real-traffic/authorise-requests.md) and
[password hashing](../handle-real-traffic/hash-passwords.md). It arrives with a release after 0.1.0.

**Not implemented yet:** HTML templates and WebSocket, and the MongoDB and SQL Server drivers.

**Planned:** contract tests generated from the declaration. Today a test boots the application and checks each answer
against the declared schemas, and `hecate.test` generates sample values from a schema.

The guide only describes what works. When a page needs something that does not exist yet, it says so.

## What hecate is not

- **Not a web page framework.** It answers with JSON. HTML rendering is planned, not available.
- **Not a Lua port of another framework.** It follows its own vocabulary, taken from the literature, so a term may
  differ from the one you know. The [glossary](../../reference/glossary.md) gives the correspondences.
- **Not for LuaJIT or old Lua.** It needs Lua 5.5. Support for Lua 5.4 is planned.
- **Not a production target on macOS or Windows.** The tools run on all three systems, so you develop where you
  like. Production is Linux.
- **Not HTTP/2 or HTTP/3 yet.** The server speaks HTTP/1.1.

## Who it is for

hecate is for developers who build JSON APIs and want the structure that FastAPI, NestJS, Symfony or Spring give,
with less weight, in Lua. It suits a team that values a contract the clients can trust, and a service that must stay
small and fast.

It asks that you read Lua. You do not need to know coroutines or libuv: the guide explains each idea when you meet
it.

## Going further

- [Key concepts](key-concepts.md): the handful of ideas that the rest of hecate is built on, one picture each.
- [The life of a request](life-of-a-request.md): what the framework does between a connection arriving and an answer
  leaving.
- [Schemas and contracts](schemas-and-contracts.md): why a schema is a runtime value and what that allows.
- [Create your first project](../start/your-first-project.md): a running bookshelf API on your machine, file by file.
