---
description: Start from an empty directory, create a project with hecate new, run it, call it with curl, then turn the generated example into your own bookshelf API and watch the contract follow.
order: 3
---

# Create your first project

*How do I go from an empty directory to my own working API?*

By the end of this page you have a small API that keeps a list of books. You created it, you ran it, you called it,
you changed it, and you tested it. You need the `hecate` executable ([install it](install-hecate.md) first), `curl`, a
terminal and a text editor. Nothing else: no Lua, no LuaRocks.

This API is the **running example** of the guide. The next parts add validation, errors, configuration and more to
the same bookshelf.

```mermaid
flowchart TD
    C["curl<br/>(a client)"] -->|"HTTP request"| A["bookshelf<br/>(your project)"]
    A -->|"JSON answer"| C
    A --- S["the books<br/>(in memory)"]
```

## 1. Create the project

Go to the directory where your projects live and run:

```sh
hecate new bookshelf
cd bookshelf
```

`hecate new` writes a complete project and prints what it did:

```text
Created bookshelf from the api template (12 files).
Next: cd bookshelf && hecate install && hecate serve --env development
```

Notice that the command names the template, `api`. It is a small API that already works: a health check and one
resource, `items`. You will turn `items` into `books` in step 5.

```mermaid
flowchart TD
    P["bookshelf/"] --> M["hecate.project.lua<br/>the manifest"]
    P --> E["main.lua<br/>starts the server"]
    P --> S["src/bookshelf/<br/>your application"]
    P --> T["tests/<br/>its tests"]
    P --> C["config/<br/>settings"]
    P --> D["docs/<br/>your documentation"]
```

The picture shows the six things you will meet. [Anatomy of a project](anatomy-of-a-project.md) says what each file is
for. For now you only need to know that your code is in `src/bookshelf/` and that `main.lua` starts it.

## 2. Install the dependencies and run the tests

The project depends on the `hecate` library. `hecate install` downloads it into the folder `lua_modules/` and writes
the file `hecate.lock`, which records exactly what it installed:

```sh
hecate install
hecate test
```

`hecate test` finds the files of `tests/` and runs them:

```text
Running 4 test(s)
2026-12-01T10:15:02Z WARNING [hecate] request refused codes={...} method=POST path=/items reason=invalid_input status=422
PASS	tests/bookshelf_test.lua (8 assertions, 0 failed, 0 errored) [....]

4 tests in 1 suite, 8 assertions: 4 passed, 0 failed, 0 errored
```

Notice the four dots: one per test, all passing. The `WARNING` line is not a failure. One test sends an invalid item on
purpose, and the application logs that it refused the request. It writes the method and the path, never the content
that was sent.

## 3. Run it

```sh
hecate serve --env development
```

`hecate serve` runs `main.lua` and keeps it running. The option `--env development` selects the
[**environment**](../../reference/glossary.md#configuration), the name of a deployment profile with its own configuration file. The generated `config/development.lua` asks for one process, which is what you want on a
laptop. Without the option the environment is `production`, which starts several worker processes.

> [!NOTE] See more: environments
> An environment is a name (`development`, `test`, `production`) that selects which file of `config/` is read, on top
> of the defaults, and environment variables can override both. [Configure an application](../make-it-serious/configure-an-application.md)
> shows the layers, the secrets and the validation of the configuration at start.

The server tells you where it listens:

```text
2026-12-01T10:15:40Z INFORMATIONAL [hecate] http.Server: listening on 127.0.0.1:8080 (loopback only) hint="..."
```

Notice `127.0.0.1` and `(loopback only)`. Only your own machine can reach the server, which is the safe default. Leave
it running and open a second terminal.

## 4. Call it

Your API speaks HTTP. A client sends a **request**: a method (`GET` reads, `POST` creates), a path, some header fields
and sometimes a body. The server sends back a **response**: a status code (`200` means done, `404` not found), header
fields and a body. Here the bodies are JSON.

```mermaid
sequenceDiagram
    participant C as curl
    participant A as bookshelf
    C->>A: GET /health
    A-->>C: 200 OK and a JSON body
```

Ask the health check, with `-i` so that curl also shows the status and the header fields:

```sh
curl -i localhost:8080/health
```

```text
HTTP/1.1 200 OK
Content-Type: application/json
Content-Length: 15
Date: Tue, 01 Dec 2026 10:15:50 GMT

{"status":"ok"}
```

Notice the first line, `200 OK`, and the header field `Content-Type: application/json`: the framework tells the
client how to read the body. The body is the Lua table `{ status = "ok" }` that the route returned, written as JSON.

Now create an item. You send JSON, so you say so with the header `Content-Type`:

```sh
curl -s -X POST localhost:8080/items -H 'Content-Type: application/json' -d '{"name":"first"}'
```

```text
{"name":"first","id":1}
```

Notice that the server added an `id` and that the members are in no particular order: JSON objects have none. List
the items and show one:

```sh
curl -s localhost:8080/items
curl -s localhost:8080/items/1
```

```text
[{"name":"first","id":1}]
{"name":"first","id":1}
```

Notice that the first answer is an array, the second a single object. Now do something wrong, and send an empty name:

```sh
curl -s -X POST localhost:8080/items -H 'Content-Type: application/json' -d '{"name":""}'
```

```text
{"detail":"The request content does not conform to the contract.","errors":[{"code":"min_length","pointer":"/name","source":"content"}],"status":422,"title":"Unprocessable Content","type":"about:blank"}
```

Notice three things. The status is `422`, which means the request was understood but its content is not acceptable. The
body is not free text: it is [**problem details**](../../reference/glossary.md#http), the standard JSON form for an HTTP error ([RFC 9457](https://www.rfc-editor.org/rfc/rfc9457)),
with a `title`, a `status` and a `detail`. And the entry in `errors` says exactly what is wrong: the value at the
JSON Pointer `/name` of the `content`, with the code `min_length`. Your code never ran: the request was refused before.

```mermaid
flowchart TD
    R["POST /items<br/>name is empty"] --> V{"does the schema<br/>accept it?"}
    V -->|"yes"| A["your action runs"] --> OK["201 and the item"]
    V -->|"no"| E["422 problem details<br/>(your code does not run)"]
```

> [!NOTE] See more: problem details
> Every error of a hecate application has this form, with the media type `application/problem+json`: a refused input,
> a missing item, a failure of your own rules. [Answer errors with problem details](../make-it-serious/map-domain-errors-to-problem-details.md)
> shows how to declare errors of your domain, such as a book that already exists.

Stop the server with Ctrl+C. It finishes the requests in progress, then exits.

## 5. Make it yours: items become books

Where does the 422 come from? From a declaration. The application says, once, what a valid item looks like. You are
going to say what a valid book looks like, in four edits: the schemas, the routes, the application that
assembles them, and the tests.

### The schemas

A [**schema**](../../reference/glossary.md#types-and-validation) is the declaration of a type: the shape of a value and the rules it must follow. The same schema checks
what comes in, shapes what goes out, and describes the API in its contract. Open `src/bookshelf/schemas.lua` and give it this content:

<!-- example: examples/bookshelf-first-project/src/bookshelf/schemas.lua -->
```lua
-- The schemas of the API: the contract of its requests and responses.
local schema = require("hecate.schema")

local schemas = {}

schemas.NewBook = schema.object({
  title = schema.string({ min_length = 1, max_length = 120 }),
  author = schema.string({ min_length = 1, max_length = 80 }),
})

schemas.BookId = schema.integer()

schemas.Book = schema.object({
  id = schemas.BookId,
  title = schema.string(),
  author = schema.string(),
})

schemas.Books = schema.array(schemas.Book)

return schemas
```

Read it from the top:

- `NewBook` is what a client must send to add a book: an object with a `title` of 1 to 120 characters and an `author`
  of 1 to 80. Both are required, and an object refuses any other property.
- `BookId` is an integer. The path `/books/{id}` uses it, so `/books/abc` is refused before your code runs.
- `Book` is what the API sends back: the same two texts and the `id` that the server chose.
- `Books` is an array of `Book`, the answer of the list.

Why two schemas for one book? A client does not choose the `id`, so what comes in and what goes out differ.

> [!NOTE] See more: schemas
> A schema is a plain Lua value, built with constructors such as `string`, `integer`, `object` and `array`, and its
> options (`min_length`, `maximum`, `pattern`) restrict it. [Validate input with schemas](../make-it-serious/validate-with-schemas.md)
> adds the other constraints (a pattern for an ISBN, a range for a year), a filter read from the query string, and
> every violation a client can receive.

### The routes

A **route** is a method, a path, the schemas of what it takes and gives, and the
[action](../../reference/glossary.md#object-model-and-architecture) that does the work. Rename the file
`src/bookshelf/items.lua` to `books.lua`, then give it this content:

<!-- example: examples/bookshelf-first-project/src/bookshelf/books.lua -->
```lua
-- The route module of the books: add, list and show, over a store that lives
-- in memory. Replace the store with a database when the project needs one.
local hecate = require("hecate")
local schemas = require("bookshelf.schemas")

local books = {}

---@class bookshelf.Store
---@field next_id integer  the id of the last book added
---@field by_id table<integer, table>  the books, by id

--- A new, empty store.
---@return bookshelf.Store
function books.store()
  return { next_id = 0, by_id = {} }
end

--- The route module of the books over `store`.
---@param store bookshelf.Store
---@return hecate.kernel.RouteModule
function books.routes(store)
  local routes = hecate.routes("books")

  routes:get("/books", {
    name = "books.list",
    summary = "Lists the books",
    responses = { [200] = schemas.Books },
    action = function()
      local list = {}
      for id = 1, store.next_id do list[#list + 1] = store.by_id[id] end
      return list
    end,
  })

  routes:get("/books/{id}", {
    name = "books.show",
    summary = "Shows a book",
    parameters = { path = { id = schemas.BookId } },
    responses = { [200] = schemas.Book, [404] = hecate.problem.NotFound, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      local book = store.by_id[assert(request.parameters.path).id]
      if not book then return hecate.problem.NotFound({ detail = "no such book" }) end
      return book
    end,
  })

  routes:post("/books", {
    name = "books.create",
    summary = "Adds a book",
    content = { ["application/json"] = schemas.NewBook },
    responses = { [201] = schemas.Book, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      store.next_id = store.next_id + 1
      local content = assert(request.content)
      local book = { id = store.next_id, title = content.title, author = content.author }
      store.by_id[book.id] = book
      return hecate.respond(201, book)
    end,
  })

  return routes
end

return books
```

The file declares three routes in a [**route module**](../../reference/glossary.md#object-model-and-architecture), a group of routes made with `hecate.routes`. Each declaration
has the same fields:

- `name` identifies the route. It is required and becomes the `operationId` of the contract.
- `summary` is one line of documentation.
- `parameters` declares the parameters of the path (and, later, of the query string), each with a schema.
- `content` declares the media type of the body a client sends, with its schema. A route that declares `content`
  requires it.
- `responses` lists the answers by status: a schema for the body, or a problem class for an error.
- `action` is the function that does the work. It receives the `request`, and what it returns becomes the response.

The action reads data that is already valid: `request.parameters.path.id` is an integer and `request.content` has a
`title` and an `author`. (`assert` only tells the type checker that these fields are set.) What the action returns
goes through the response schema. A table gives `200` with JSON. `hecate.respond(201, book)` chooses another status.
A problem returned by the action, here `NotFound`, becomes an error answer.

```mermaid
flowchart TD
    Q["request"] --> R["router<br/>finds the route"]
    R --> I["inputs checked<br/>against the schemas"]
    I --> A["your action"]
    A --> S["response<br/>shaped by its schema"]
    I -.->|"invalid"| P["422 problem details"]
```

The picture is the path of every request through your code. The dotted arrow is the shortcut a bad input takes. The
store is two numbers and a table in memory, so the books are lost when the application stops. A database replaces it
when you need one.

### The application

`src/bookshelf/init.lua` assembles the routes into the application. It only needs two changes, the name of the module
it requires and the call that builds the routes:

```lua
local books = require("bookshelf.books")
-- ...
  return { app.health_routes(), books.routes(store or books.store()) }
```

Everything else is unchanged: the health route, and `application(options)` that builds a `hecate.Application` from
the routes. `main.lua` calls it.

### The tests

The generated tests still talk about items. Replace `tests/bookshelf_test.lua` with a file of your own, called
`tests/books_test.lua` (delete the old one):

<!-- example: examples/bookshelf-first-project/tests/books_test.lua -->
```lua
-- `hecate test` runs this file with `hecate.test`. The first lines let other
-- runners that offer the same case API run it too.
local harness_ok, harness = pcall(require, "harness.test")
local test = harness_ok and harness or require("hecate.test")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")

local T = test.Case("BooksTest")

--- Boots the application over a new, empty store and gives `body` a client
--- that sends requests to it without opening a socket. `hecate test` runs
--- each test in a reactor already; another runner may not.
local function with_client(body)
  local function run()
    body((require("hecate.test").boot({ routes = bookshelf.routes() })))
  end
  if harness_ok then return reactor.run(run) end
  return run()
end

function T:test_the_health_check_answers_ok()
  with_client(function(client)
    local response = client:get("/health")
    self:assert_equal(200, response.status)
    self:assert_equal("ok", response:read_json().status)
  end)
end

function T:test_a_book_is_added_then_shown_and_listed()
  with_client(function(client)
    local added = client:post("/books", { json = { title = "Dune", author = "Frank Herbert" } })
    self:assert_equal(201, added.status)
    self:assert_equal(1, added:read_json().id)
    local shown = client:get("/books/1"):read_json()
    self:assert_equal("Dune", shown.title)
    self:assert_equal("Frank Herbert", shown.author)
    self:assert_equal(1, #client:get("/books"):read_json())
  end)
end

function T:test_an_unknown_book_is_a_404_problem()
  with_client(function(client)
    local response = client:get("/books/99")
    self:assert_equal(404, response.status)
    self:assert_equal("application/problem+json", response.fields:get("Content-Type"))
  end)
end

function T:test_a_book_without_an_author_is_a_422_problem()
  with_client(function(client)
    local response = client:post("/books", { json = { title = "Dune" } })
    self:assert_equal(422, response.status)
    self:assert_equal("/author", response:read_json().errors[1].pointer)
  end)
end

return T
```

A test file returns a [**test case**](../../reference/glossary.md#testing): a class whose methods named `test_...` are the tests. `with_client` boots the
whole application in the test and gives it a client that sends requests without opening a socket, so a test is fast
and needs no port. Each test then sends a request and asserts on the response: its status, the media type, a pointer
in the problem details. The lines at the top that look for `harness.test` let another test runner run the file as
well; under `hecate test` they change nothing.

> [!NOTE] See more: testing
> `test.boot` also replaces services with fakes and reports which routes your tests never reached.
> [Test an application](test-an-application.md) covers it, with the assertions, the filters and the property checks
> over values generated from a schema.

Run them:

```sh
hecate test
```

```text
Running 4 test(s)
2026-12-01T10:31:07Z WARNING [hecate] request refused codes={...} method=POST path=/books reason=invalid_input status=422
PASS	tests/books_test.lua (11 assertions, 0 failed, 0 errored) [....]

4 tests in 1 suite, 11 assertions: 4 passed, 0 failed, 0 errored
```

Notice that the file name changed and that there are 11 assertions now. The `WARNING` is the refused request of the
`422` test again.

## 6. Run it again and call the books

```sh
hecate serve --env development
```

In the second terminal, add a book, then list the books:

```sh
curl -s -X POST localhost:8080/books -H 'Content-Type: application/json' -d '{"title":"Dune","author":"Frank Herbert"}'
curl -s localhost:8080/books
```

```text
{"title":"Dune","author":"Frank Herbert","id":1}
[{"title":"Dune","author":"Frank Herbert","id":1}]
```

Notice the three members of a book. The data in the answer is the data your schema declares, and only that.

Leave out the author, then ask for a book that does not exist:

```sh
curl -s -X POST localhost:8080/books -H 'Content-Type: application/json' -d '{"title":"Dune"}'
curl -s localhost:8080/books/99
```

```text
{"detail":"The request content does not conform to the contract.","errors":[{"code":"required","pointer":"/author","source":"content"}],"status":422,"title":"Unprocessable Content","type":"about:blank"}
{"detail":"no such book","status":404,"title":"Not Found","type":"about:blank"}
```

Notice that the first error is `required` at `/author`: the schema made the author mandatory, and you wrote no code
for it. The second is the `NotFound` problem that your action returned, with the `detail` you wrote.

Two mistakes are common, so here is what they look like. Forgetting `-H 'Content-Type: application/json'` answers `415
Unsupported Media Type`, because the route declared that it reads JSON and the server does not guess. Sending the
wrong method to a path, `DELETE /books/1` for example, answers `405 Method Not Allowed` with an `Allow` field that
lists the methods that work.

## 7. Change a rule and watch the contract follow

Open `schemas.lua` again and lower the limit of the title: change `max_length = 120` to `max_length = 20` in `NewBook`.
Stop the server, start it again and send a long title:

```sh
curl -s -X POST localhost:8080/books -H 'Content-Type: application/json' -d '{"title":"Dune Messiah, the second novel of the cycle","author":"Frank Herbert"}'
```

```text
{"detail":"The request content does not conform to the contract.","errors":[{"code":"max_length","pointer":"/title","source":"content"}],"status":422,"title":"Unprocessable Content","type":"about:blank"}
```

Notice the code `max_length` at `/title`. You changed one number and the behaviour changed. Now the part that makes
hecate worth learning. Write the **contract** of your API, the machine-readable description of every route, with its
inputs and outputs:

```sh
hecate contract export --output openapi.json --pretty
hecate contract lint openapi.json
```

The first command writes an OpenAPI 3.1 document, the standard format that other tools read. Open it. It lists the
paths `/books`, `/books/{id}` and `/health`, and in `POST /books` it contains the request body that you declared (here on fewer lines):

```json
"schema": {
  "additionalProperties": false,
  "properties": {
    "author": { "maxLength": 80, "minLength": 1, "type": "string" },
    "title": { "maxLength": 20, "minLength": 1, "type": "string" }
  },
  "required": ["author", "title"],
  "type": "object"
}
```

Notice `"maxLength": 20`: the new limit is already there, and `422` is among the declared answers of the route. You
wrote no second file. The server and the contract are computed from the same schemas, so they cannot disagree. The
second command checks the document against the rules of a good OpenAPI contract and exits with a failure status when
it finds an error.

Put the limit back to 120 before you move on, so that your project matches the next guides.

> [!NOTE] See more: the contract
> The contract is more than a file: an application can also serve it at a path of its own, for a viewer, and
> `hecate contract diff` lists what a change broke for existing clients. [Serve and export the contract](../make-it-serious/serve-and-export-the-contract.md)
> shows both.

## What you have now

You created a project from nothing, installed it, ran its tests, started it, called it with curl, and replaced a
generated resource with your own. You saw the three declarations that drive everything: schemas, routes and tests. And
you saw that an invalid request is refused by the declaration, with problem details that say what to fix, before your
code runs.

Your project is the same as `examples/bookshelf-first-project`, the tested project that these pages include, if you
want to compare.

## Going further

- [Anatomy of a project](anatomy-of-a-project.md): what each file and folder you just used is for, and which ones you
  will edit. Read it next.
- [Everyday commands](create-and-run-a-project.md): `hecate test`, `serve`, `contract`, `doc` and the commands that keep
  your dependencies up to date.
- [Test an application](test-an-application.md): write test cases, replace a service with a fake, and see which routes
  your tests never reached.
- [Validate input with schemas](../make-it-serious/validate-with-schemas.md): an ISBN pattern, a range of years, a
  filter on the list, and every violation a client can receive.
- [Answer errors with problem details](../make-it-serious/map-domain-errors-to-problem-details.md): declare your own
  errors, such as a book that is already on the shelf.
- [Key concepts](../discover/key-concepts.md): the map of the ideas behind what you just used.
