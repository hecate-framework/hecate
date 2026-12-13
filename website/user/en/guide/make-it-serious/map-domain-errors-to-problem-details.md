---
description: Answer every error of the bookshelf in the standard form of RFC 9457 problem details - the built-in classes, your own with problem.define, returning or raising a problem, what happens to an unexpected error, extra header fields, and errors.expose_details.
order: 3
---

# Answer errors with problem details

*When something goes wrong, what does my API answer, and how do I make it say something useful?*

Your bookshelf now refuses invalid input. But other things go wrong. The ISBN is valid and already on the shelf. The
book that a client asks for does not exist. A bug raises an error. A client that gets only "error" cannot react. This
page makes every error of the bookshelf say what happened, in one standard form, without leaking what should stay
inside. The code is the project `examples/bookshelf-validated`, as in [Validate input with schemas](validate-with-schemas.md).

## 1. One form for every error

An HTTP answer already has a status code: `404`, `409`, `500`. The status says the class of the error. It does not say
which book, or why. **Problem details** ([RFC 9457](https://www.rfc-editor.org/rfc/rfc9457)) is the standard JSON object
that completes it, with the media type `application/problem+json`. It has four members that every client can rely on:

- `type`: a URI that identifies the kind of problem (`about:blank` when the status says it all);
- `title`: a short, human-readable name of the kind of problem, the same every time;
- `status`: the HTTP status, repeated;
- `detail`: a sentence about this occurrence, for the person who reads it.

A problem may add members of its own, called **extensions**. A client written once can handle the errors of any API
that follows the standard, yours included.

In hecate a problem details object is a [class](../../reference/glossary.md#object-model-and-architecture) of the
object model, and a subclass of `hecate.core.Error`. Because it is an error, you can **return** it from an action or
**raise** it from any depth. Either way the application answers it.

```mermaid
flowchart TD
    A["inputs refused<br/>by a schema"] --> P["problem details"]
    B["a problem<br/>you return or raise"] --> P
    C["any other error<br/>a bug, a lost database"] --> G["generic 500<br/>no cause shown"]
    G --> P
    P --> R["application/problem+json"]
```

Three kinds of errors reach the client, and all three leave as problem details. The refusals of the schemas (`422`) you
met in the previous page. The problems you raise yourself are the subject of this page. And an error that is not a
problem becomes a generic `500`, which section 6 explains.

## 2. Use a built-in problem: the book that is not there

`hecate.problem` has one class per common status. The title of each is the reason phrase of its status, its `type` is
`about:blank`, and its stable code is `hecate.problem.<Name>`.

| Status | Class | Status | Class |
|---|---|---|---|
| 400 | `BadRequest` | 408 | `RequestTimeout` |
| 401 | `Unauthorized` | 409 | `Conflict` |
| 403 | `Forbidden` | 410 | `Gone` |
| 404 | `NotFound` | 412 | `PreconditionFailed` |
| 405 | `MethodNotAllowed` | 413 | `ContentTooLarge` |
| 406 | `NotAcceptable` | 415 | `UnsupportedMediaType` |
| 422 | `UnprocessableContent` | 429 | `TooManyRequests` |
| 500 | `InternalServerError` | 502 | `BadGateway` |
| 503 | `ServiceUnavailable` | 504 | `GatewayTimeout` |

You build an occurrence by calling the class with two optional fields. In the bookshelf, `catalogue.find_book` does it
when a book is missing:

```lua
return hecate.problem.NotFound({
  detail = "No book has this id.",
  extensions = { id = id },
})
```

`detail` is a string you write for the client. It is never an error message. `extensions` are extra members of the JSON
object. The names `type`, `title`, `status`, `detail` and `instance` are reserved, and so is any field other than
`detail`, `extensions` and `fields`: the class refuses them with an `ArgumentError`. A value that JSON cannot carry (a
function, a coroutine, a userdata, a number that is not finite) is refused at the first level of `extensions`. Nested
deeper, it turns the answer into a generic `500`, logged at `error`.

The action of `GET /books/{id}` just returns what `find_book` gives, a book or a problem. See it with
`hecate run tour/not_found.lua`:

<!-- example: examples/bookshelf-validated/tour/not_found.lua -->
```lua
-- A book that is not on the shelf: the action returns a built-in problem.
-- Run it from the project directory: `hecate run tour/not_found.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

reactor.run(function()
  local client = test.boot({ routes = bookshelf.routes() })

  local missing = client:get("/books/42")
  print(missing.status, missing.fields:get("Content-Type"))
  -- Prints: 404	application/problem+json
  print(json.encode(missing:read_json(), { pretty = true, canonical = true }))
  -- Prints: {
  --   "detail": "No book has this id.",
  --   "id": 42,
  --   "status": 404,
  --   "title": "Not Found",
  --   "type": "about:blank"
  -- }
end)
```

Notice the media type of the answer and the five members. `title` and `status` come from the class, `detail` and `id`
from your code, and `type` is `about:blank`, the value that means "nothing more than the status". The answer has no
`instance` member.

## 3. Declare your own problem: the ISBN already on the shelf

Some errors belong to your domain, and no built-in class says them. `hecate.problem.define(name, options)` declares a
class. This is `src/bookshelf/problems.lua`:

<!-- example: examples/bookshelf-validated/src/bookshelf/problems.lua -->
```lua
-- The errors of the domain, as problem details (RFC 9457).
local hecate = require("hecate")

local problems = {}

--- A book with this ISBN is already on the shelf.
problems.DuplicateIsbn = hecate.problem.define("DuplicateIsbn", {
  status = 409,
  title = "Duplicate ISBN",
  type = "https://bookshelf.example/problems/duplicate-isbn",
})

--- A book names an author that does not exist.
problems.UnknownAuthor = hecate.problem.define("UnknownAuthor", {
  status = 422,
  title = "Unknown author",
  type = "https://bookshelf.example/problems/unknown-author",
})

return problems
```

The options say what is the same every time the problem occurs:

- `status` is an integer from 400 to 599, here `409 Conflict`: the request conflicts with the state of the shelf.
- `title` is a non-empty string.
- `type` is a URI that identifies the problem. The default is `about:blank`. A client can compare it to know exactly
  which problem it got, even if you later reword the title. It does not have to be a page that exists, but it is kind to
  make it one that documents the problem.
- `code` is the stable code of the class. It defaults to `app.problem.<name>`, so `app.problem.DuplicateIsbn` here. A code
  in the `hecate.` namespace belongs to the framework and is refused.

Each of these mistakes raises an `ArgumentError` at once, when the module that declares the class loads, so a typo
cannot wait for the first request to be found.

## 4. Return or raise

There are two ways to answer a problem. You **return** it when the action itself decides the answer, as `find_book` does.
You **raise** it with `error(...)` when the decision is made deep in code that the action calls, where returning a
value up through every function would be awkward. This is the domain of the bookshelf, `src/bookshelf/catalogue.lua`:

<!-- example: examples/bookshelf-validated/src/bookshelf/catalogue.lua -->
```lua
-- The domain: authors and books, kept in memory. It knows nothing about
-- HTTP; it reports a broken rule by raising a problem, which the framework
-- answers.
local hecate = require("hecate")
local problems = require("bookshelf.problems")

local catalogue = {}

---@class bookshelf.NewBook
---@field title string
---@field isbn string
---@field author_id integer
---@field year? integer

---@class bookshelf.Store
---@field authors table[]  by id
---@field books table[]  by id
---@field isbns table<string, true>  the ISBNs on the shelf

--- A new, empty catalogue.
---@return bookshelf.Store
function catalogue.new()
  return { authors = {}, books = {}, isbns = {} }
end

--- Adds an author.
---@param shelf bookshelf.Store
---@param name string
---@return table author
function catalogue.add_author(shelf, name)
  local author = { id = #shelf.authors + 1, name = name }
  shelf.authors[author.id] = author
  return author
end

--- Adds a book. Raises `UnknownAuthor` or `DuplicateIsbn`.
---@param shelf bookshelf.Store
---@param new bookshelf.NewBook
---@return table book
function catalogue.add_book(shelf, new)
  if not shelf.authors[new.author_id] then
    error(problems.UnknownAuthor({
      detail = "No author has this id.",
      extensions = { author_id = new.author_id },
    }))
  end
  if shelf.isbns[new.isbn] then
    error(problems.DuplicateIsbn({
      detail = "A book with this ISBN is already on the shelf.",
      extensions = { isbn = new.isbn },
    }))
  end
  local book = {
    id = #shelf.books + 1,
    title = new.title,
    isbn = new.isbn,
    author_id = new.author_id,
    year = new.year,
  }
  shelf.books[book.id] = book
  shelf.isbns[book.isbn] = true
  return book
end

--- Finds a book, or returns the 404 problem.
---@param shelf bookshelf.Store
---@param id integer
---@return table|hecate.kernel.problem.ProblemDetails
function catalogue.find_book(shelf, id)
  return shelf.books[id] or hecate.problem.NotFound({ detail = "No book has this id.", extensions = { id = id } })
end

--- The books that match a filter, in the order they were added.
---@param shelf bookshelf.Store
---@param filter { author_id?: integer, from_year?: integer, limit: integer }
---@return table[]
function catalogue.list_books(shelf, filter)
  local list = {}
  for _, book in ipairs(shelf.books) do
    local wanted = (filter.author_id == nil or book.author_id == filter.author_id)
      and (filter.from_year == nil or (book.year ~= nil and book.year >= filter.from_year))
    if wanted then
      list[#list + 1] = book
      if #list == filter.limit then break end
    end
  end
  return list
end

return catalogue
```

The domain knows nothing about HTTP. It does not build a response, choose a status or touch a request. It says what
rule was broken, with the problem classes of `problems.lua`. `add_book` checks the author first, then the ISBN, and
raises the matching problem. The action of `POST /books` has one line: it calls `catalogue.add_book` and answers `201`
with the result. When the call raises, the action never reaches the answer; the application catches the problem and
answers it.

Who catches it? The **guard**, a function that wraps every request. It sits inside the filters and around the action, and
turns what escapes into a response:

```mermaid
flowchart TD
    R["request"] --> A["action"]
    A --> D["catalogue.add_book"]
    D -->|"error(problem)"| Gd["guard"]
    A -->|"return problem"| Gd
    Gd --> P["409 problem details"]
```

Run `hecate run tour/domain_errors.lua`:

<!-- example: examples/bookshelf-validated/tour/domain_errors.lua -->
```lua
-- Two rules of the domain, broken: the same ISBN twice, and a book of an
-- author who does not exist. Run it from the project directory:
-- `hecate run tour/domain_errors.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local problems = require("bookshelf.problems")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A problem class is declared once, in `problems.lua`. It has a stable code.
print(problems.DuplicateIsbn.code)
-- Prints: app.problem.DuplicateIsbn

reactor.run(function()
  local client = test.boot({ routes = bookshelf.routes() })
  client:post("/authors", { json = { name = "Frank Herbert" } })
  local dune = { title = "Dune", isbn = "9780441172719", author_id = 1 }
  client:post("/books", { json = dune })

  -- The same ISBN a second time: the domain raises DuplicateIsbn.
  local duplicate = client:post("/books", { json = dune })
  print(duplicate.status, duplicate.fields:get("Content-Type"))
  -- Prints: 409	application/problem+json
  print(pretty(duplicate:read_json()))
  -- Prints: {
  --   "detail": "A book with this ISBN is already on the shelf.",
  --   "isbn": "9780441172719",
  --   "status": 409,
  --   "title": "Duplicate ISBN",
  --   "type": "https://bookshelf.example/problems/duplicate-isbn"
  -- }

  -- The refusal changed nothing: the shelf still holds one book.
  print(#client:get("/books"):read_json())
  -- Prints: 1

  -- A book of author 7, who does not exist: the domain raises UnknownAuthor.
  local stranger = { title = "Emma", isbn = "9780141439587", author_id = 7 }
  local unknown = client:post("/books", { json = stranger })
  print(unknown.status, pretty(unknown:read_json()))
  -- Prints: 422	{
  --   "author_id": 7,
  --   "detail": "No author has this id.",
  --   "status": 422,
  --   "title": "Unknown author",
  --   "type": "https://bookshelf.example/problems/unknown-author"
  -- }
end)
```

Read the prints. The code of the class is the one the default gave. The second ISBN is answered `409` with the media type
of problem details. Notice that the `title` and the `type` are the ones you declared, and that `detail` and `isbn` are the
ones of this occurrence: the client can show the sentence and compare the `type`. The shelf still holds one book, because
the check comes before the change. The last answer is a `422` too, but it is not the `422` of the schemas: its `type` is
yours, and it has no `errors` list. It is a request that was understood and valid in form, but that refers to an author who
does not exist.

## 5. Tell the contract which problems a route can answer

A route lists the problems it may answer in `responses`, next to the schemas, as `books.lua` does for `POST /books`:

```lua
responses = {
  [201] = schemas.Book,
  [409] = problems.DuplicateIsbn,
  [422] = hecate.problem.UnprocessableContent,
},
```

The declaration is documentation that the contract publishes: `hecate contract export` lists `409` and `422` for this
route, with the media type `application/problem+json`, so a client generated from the contract knows to handle them. It
changes nothing at run time. An action can raise a problem its route does not declare, and the answer is the same. But a
route that hides a status from its contract surprises the clients that trust the contract, so declare what you raise.

## 6. What a bug looks like to the client

The problems above are errors you thought of. What about the ones you did not? A typo, a nil, a database that goes away.
The error is not a problem, so the guard does not know what status to give it. It answers a generic `500` and writes the
real cause in the log. Run `hecate run tour/unexpected.lua`:

<!-- example: examples/bookshelf-validated/tour/unexpected.lua -->
```lua
-- A bug in the code: an error that is not a problem. Run it from the project
-- directory: `hecate run tour/unexpected.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local hecate = require("hecate")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A route whose action fails the way a bug or a lost database does. The
-- level 0 leaves out the position of the error in the message.
local flaky = hecate.routes("flaky")
flaky:get("/flaky", {
  name = "flaky.show",
  action = function() error("database connection lost: 10.0.0.5", 0) end,
})

reactor.run(function()
  -- Production: the answer says nothing about the cause.
  local client = test.boot({ routes = { flaky } })
  local failed = client:get("/flaky")
  print(failed.status, pretty(failed:read_json()))
  -- Prints: 500	{
  --   "detail": "The server could not process the request.",
  --   "status": 500,
  --   "title": "Internal Server Error",
  --   "type": "about:blank"
  -- }

  -- Development: `expose_details` adds a `debug` member to the answer.
  local verbose = test.boot({ routes = { flaky }, expose_details = true })
  local debugged = verbose:get("/flaky")
  print(pretty(debugged:read_json().debug))
  -- Prints: {
  --   "error": "string",
  --   "message": "database connection lost: 10.0.0.5"
  -- }
end)
```

The first answer is the one a client always gets. Notice what it does not say: nothing of `database connection lost`, nor
of the address `10.0.0.5`. The message of an error can hold a host name, a path, a query, even a secret. It never reaches
the client. It stays on the server, in the log, which the guard writes through the logger of the application at the
level `error`. (A problem below 500 is a normal answer, never logged; a problem from 500 is logged at `error`.) Without a
logger or a configuration, the guard writes through the default logger of `hecate.log` to the standard error stream, so
a `500` is never silent. The record carries the message, the class (`error_class`) and the code (`error_code`) of the
error, the method, the path without its query string, and the traceback where the error was raised.

The second print is for development. When `errors.expose_details` is `true`, a generic `500` carries a `debug` member:
the class name of the error (`string` here, because the error is a plain Lua string), its message and, when it is
known, its traceback. The `detail` and the extensions of a problem you wrote are always shown, with or without the key:
you chose them. The key is `false` by default. Turn it on in `config/development.lua` and `config/test.lua` only. If it
is `true` in the `production` environment, the application logs the warning `expose_details_in_production` at start. The
same key adds the `message` of each violation to a `422`. See [Configure an application](configure-an-application.md).

## 7. What the guard does, in one place

The guard turns what escapes the filters and the action into a response:

- a **problem**, returned or raised, answers with its own status, title, type, detail and extensions;
- an **error of `hecate.http` that carries a client status** (a malformed form, content over the limit) answers that
  status;
- **anything else** answers a generic `500`.

The `422` of invalid inputs does not come from the guard: the step that reads the inputs answers it before the action
runs, with one entry per [violation](../../reference/glossary.md#types-and-validation), at most 100. A `ValidationError`
that your own code raises (with `schema:check` for example) is not about the request, so it is a `500`. To answer a `422`
from an action, return or raise `UnprocessableContent`. Cancellation and deadline errors are never caught: they belong
to the [scope](../../reference/glossary.md#concurrency) that raised them.

> [!NOTE] See more: the path of a request
> The guard is one element of a chain around your action, with the filters (authentication, CORS) outside it.
> [Filters](../handle-real-traffic/filters.md) explains the chain, and a filter can answer a problem before the action
> runs. [Key concepts](../discover/key-concepts.md) draws the whole path.

## 8. Header fields on a problem

Some answers need a header field. A `401` carries `WWW-Authenticate`, a `405` carries `Allow`, a `429` or a `503` carries
`Retry-After` ([RFC 9110](https://www.rfc-editor.org/rfc/rfc9110)). Give them in `fields`, a name to a string, or to a
list of strings for several field lines:

```lua
return hecate.problem.Unauthorized({
  fields = { ["WWW-Authenticate"] = 'Bearer realm="api"' },
})
```

The fields go to the response, never to the JSON object nor to the contract of the route, and they apply to a problem you
return or raise. A name that is not a token or a value with a control character raises an `ArgumentError` when the problem
is built. So do `Content-Type`, `Content-Length`, `Transfer-Encoding` and `Connection`, which the kernel sets itself.

## Going further

- [Configure an application](configure-an-application.md): the next page of the path. `errors.expose_details`, the
  environments, and how a real application keeps its configuration and secrets.
- [Log structured records](log-structured-records.md): the guard logs the real cause of a `500`. Learn what a record
  holds, how to keep a context and how to hide secrets.
- [Filters](../handle-real-traffic/filters.md): answer a `401` or a `403` before the action runs, with the chain that
  wraps your routes.
- [Test an application](../start/test-an-application.md): assert on the status, the `type` and the extensions of the
  problems above, as the tests of the project do.
- [Before going to production](before-going-to-production.md): the checklist of error details and logging.

## Going deeper

### A request without a body

A route that declares `content` requires its body: a request without one is a `422`, the schema reporting the missing
value. To accept a request with no body, add `content_optional = true` to the declaration of the route. The input step
then lets an empty body through, with or without a `Content-Type` field, and the action reads `request.content` as `nil`.
A body that is not empty is validated as before: one that does not conform is a `422`, malformed JSON a `400`, another
media type, or none, a `415`. The flag needs a declared `content` and a boolean value; the declaration is refused
otherwise, with the reason `invalid_content_optional`.

### The log of a refused input

The input step logs each answer it builds (`422`, `400` and `415`) at `warning`, with the message `request refused`,
through the same logger as the guard. This is the `WARNING` line that you saw in the tests. The record has the `method`,
the `path` without the query string, the `status`, a `reason` (`invalid_input`, `malformed_content`,
`unsupported_media_type`, `repeated_content_type` or `content_too_large`) and, for a `422`, the `codes` of the violations.
It never holds a value, a parameter name or a JSON Pointer: a query can carry a credential, and a key can be personal
data. A request whose inputs conform logs nothing. While `errors.expose_details` is `false`, the causes of an error in
the guard's record are named by class and code only, never by their messages.

### Without the kernel

An action given directly to `hecate.http.Server` has no guard. It builds its problem details with
`http.problem.response(status, detail?)`, as [Serve HTTP](../handle-real-traffic/serve-http.md#answer-errors-with-problem-details) shows.
