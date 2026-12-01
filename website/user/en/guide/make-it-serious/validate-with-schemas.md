---
description: Add real rules to the bookshelf API with hecate.schema - lengths, a pattern, a range, optional and default values, a filter read from the query string - see exactly what a client receives when it breaks them, and learn the rest of the schema vocabulary.
order: 2
---

# Validate input with schemas

*A client can send anything. How do I make sure my code only ever sees valid data, and tell the client what to fix?*

Your bookshelf already refuses an empty title. Real data has more rules. An ISBN has 13 digits. A year is not 12. A list
can be filtered by author. This page adds those rules to the bookshelf, one at a time, and shows what the client
receives each time it breaks one. The code is the project `examples/bookshelf-validated`, which continues the project of
[Create your first project](../start/your-first-project.md).

## 1. Where validation happens

When a request arrives, hecate reads its inputs (the path, the query string, the body), checks them against the schemas
your route declared, and only then calls your action. A bad input never reaches your code.

```mermaid
flowchart TD
    R["request"] --> I["read the inputs<br/>path, query, body"]
    I --> V{"do the schemas<br/>accept them?"}
    V -->|"yes"| A["your action<br/>receives valid data"]
    V -->|"no"| E["422 problem details<br/>one entry per violation"]
    A --> S["response<br/>shaped by its schema"]
```

A [schema](../../reference/glossary.md#types-and-validation) is the declaration of a type: what shape a value has and
which rules it must follow. It is a plain Lua value, built once, that never changes. One schema does three jobs: it
**validates** what comes in, it **shapes** what goes out, and it **describes** the API in the contract. The rest of this
page shows each job on the bookshelf.

> [!NOTE] See more: why a schema is a value
> Because a schema is data and not a comment, the framework can run it, convert with it and publish it, and the three
> cannot disagree. [Schemas and contracts](../discover/schemas-and-contracts.md) explains the idea, the difference
> between validating, coercing and building, and the limits of the translation to JSON Schema.

## 2. Declare the rules of a book

Here is the file `src/bookshelf/schemas.lua` of the validated bookshelf. A book now has an ISBN, an author and an optional
year, and authors are a resource of their own.

<!-- example: examples/bookshelf-validated/src/bookshelf/schemas.lua -->
```lua
-- The schemas of the API: the contract of its requests and responses.
local schema = require("hecate.schema")

local schemas = {}

-- An ISBN-13 written without hyphens: 13 digits that start with 978 or 979.
schemas.Isbn = schema.string({ pattern = "^97[89]%d+$", min_length = 13, max_length = 13 })

-- The first printed book is older than 1450; the upper bound leaves room for
-- announcements.
schemas.Year = schema.integer({ minimum = 1450, maximum = 2100 })

schemas.AuthorId = schema.integer({ minimum = 1 })
schemas.BookId = schema.integer({ minimum = 1 })

schemas.NewAuthor = schema.object({
  name = schema.string({ min_length = 1, max_length = 80 }),
})

schemas.Author = schema.object({
  id = schemas.AuthorId,
  name = schema.string(),
})

schemas.Authors = schema.array(schemas.Author)

schemas.NewBook = schema.object({
  title = schema.string({ min_length = 1, max_length = 120 }),
  isbn = schemas.Isbn,
  author_id = schemas.AuthorId,
  year = schema.optional(schemas.Year),
})

schemas.Book = schema.object({
  id = schemas.BookId,
  title = schema.string(),
  isbn = schema.string(),
  author_id = schemas.AuthorId,
  year = schema.optional(schema.integer()),
})

schemas.Books = schema.array(schemas.Book)

-- The filter of `GET /books`: every value of a query string is a text, which
-- the framework converts to the declared type before it validates it.
schemas.BookFilter = {
  author_id = schema.optional(schemas.AuthorId),
  from_year = schema.optional(schemas.Year),
  limit = schema.default(schema.integer({ minimum = 1, maximum = 100 }), 20),
}

return schemas
```

Each rule is an option of a constructor:

- `schema.string` takes `min_length` and `max_length`. The title is 1 to 120 characters, and the name of an author 1 to
  80.
- `schema.integer` takes `minimum` and `maximum`. A base type restricted by a rule is a
  [refinement type](../../reference/glossary.md#types-and-validation): "an integer from 1450 to 2100". `integer`
  accepts only whole numbers, so `1965.0` is refused.
- `pattern` restricts a string to the texts that match a Lua pattern. `^97[89]%d+$` reads: the start, `97`, one of `8`
  or `9`, one or more digits, the end. Together with the length of 13 it describes an ISBN-13 without hyphens. A Lua
  pattern is not a regular expression: it has no `{13}` and no `|`, which is why the length is a separate rule.
- `schema.optional` makes a property of an object optional. Without it, a property is required. `year` is optional.
- `schema.default(inner, value)` makes a property optional and gives it a value when it is absent. The filter below
  uses it for `limit`.
- `schema.object` lists the properties. An object refuses a property that it does not declare, with the violation
  `additional_properties`. The option `additional_properties = true` accepts them instead.

Three schemas are declared once and reused (`Isbn`, `Year`, `AuthorId`). That is the point of schemas being values: the
rule of an ISBN lives in one place, and the request and the filter share it.

Why do `NewBook` and `Book` differ? A client does not choose the `id`, so it is not in what comes in. And the response
schema is looser on purpose: the response only has to describe what the server sends.

## 3. What the client reads when it breaks a rule

The script `tour/violations.lua` of the project shows it. Run it from the project directory with
`hecate run tour/violations.lua`. It starts with the schema alone. `validate` checks a value and returns every
violation, not only the first.

<!-- example: examples/bookshelf-validated/tour/violations.lua -->
```lua
-- What the schemas of bookshelf refuse, and what the client reads. Run it
-- from the project directory: `hecate run tour/violations.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local schemas = require("bookshelf.schemas")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A schema alone: `validate` returns every violation, not only the first.
local content = { title = "", isbn = "12345", author_id = 1, year = 1200 }
local ok, violations = schemas.NewBook:validate(content)
print(ok, #assert(violations))
-- Prints: false	4
for _, violation in ipairs(assert(violations)) do
  print(violation.path, violation.code, violation.message)
  -- Prints: /isbn	min_length	the string is shorter than 13
  -- /isbn	pattern	the string does not match the pattern
  -- /title	min_length	the string is shorter than 1
  -- /year	minimum	the value is less than 1450
end

reactor.run(function()
  -- The client sends requests to the application without a socket.
  local client = test.boot({ routes = bookshelf.routes() })
  client:post("/authors", { json = { name = "Frank Herbert" } })

  -- The same content, sent to the route: the framework answers the 422.
  local refused = client:post("/books", { json = content })
  print(refused.status, refused.fields:get("Content-Type"))
  -- Prints: 422	application/problem+json
  print(pretty(refused:read_json()))
  -- Prints: {
  --   "detail": "The request content does not conform to the contract.",
  --   "errors": [
  --     {
  --       "code": "min_length",
  --       "pointer": "/isbn",
  --       "source": "content"
  --     },
  --     {
  --       "code": "pattern",
  --       "pointer": "/isbn",
  --       "source": "content"
  --     },
  --     {
  --       "code": "min_length",
  --       "pointer": "/title",
  --       "source": "content"
  --     },
  --     {
  --       "code": "minimum",
  --       "pointer": "/year",
  --       "source": "content"
  --     }
  --   ],
  --   "status": 422,
  --   "title": "Unprocessable Content",
  --   "type": "about:blank"
  -- }

  -- Content that conforms reaches the action; the answer is the book.
  local added = client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  print(added.status, pretty(added:read_json()))
  -- Prints: 201	{
  --   "author_id": 1,
  --   "id": 1,
  --   "isbn": "9780441172719",
  --   "title": "Dune"
  -- }
end)
```

The first print says the value is not valid and that there are four violations. Notice the list below it: each
violation has a `path`, a **JSON Pointer** ([RFC 6901](https://www.rfc-editor.org/rfc/rfc6901)) that names the wrong
value (`/isbn` is the property `isbn` of the object), a `code` that is stable, and a `message` for people. The ISBN
broke two rules, so it appears twice, and the list is sorted by path. The codes are listed in
[Schema keywords and formats](../../reference/schema-keywords-and-formats.md#violation-codes).

The script then sends the same content to the route. (The `WARNING` lines that appear on your screen while it runs are the
log of the refused requests, on the error stream. They are not part of what the script prints.) The client of the test sends requests without a socket, so the
script needs no server. Notice that the answer has the media type `application/problem+json`: it is
[problem details](../../reference/glossary.md#http) ([RFC 9457](https://www.rfc-editor.org/rfc/rfc9457)), the standard
form of an HTTP error. Each violation became an entry of `errors`, with the `pointer`, the `code`, and the `source` of the
wrong value: `content` for the body, and `path`, `query`, `header` or `cookie` for the other inputs. The client can show
each message next to the right field of its form.

Two things the answer does not contain. It does not contain the rejected value: a query string or a body can carry a
credential, and the framework never echoes one. And it does not contain the `message` of each violation. The key
`errors.expose_details` turns the messages on; set it in `config/development.lua` and `config/test.lua` only.

The last lines show the other side. Content that conforms reaches the action, and the answer is the book. Notice that
the book has no `year`: it was absent in the request, and an absent optional property is simply omitted.

> [!NOTE] See more: the shape of every error
> The `422` of the inputs is one kind of problem details. A missing book is a `404`, an ISBN already on the shelf is a
> `409`. [Answer errors with problem details](map-domain-errors-to-problem-details.md) shows how to declare and answer
> the errors of your own domain, and what the application does with any other error.

## 4. Filter a list: a query string is text

A client asks for the books of an author, or published from a year, by writing `GET /books?author_id=2&from_year=1900`.
A query string is text: `1900` arrives as the characters `"1900"`. **Coercion** converts a text to a typed value, using
the type the schema declares. The conversion happens before validation, and your action reads numbers.

The route declares the filter in `parameters.query`, a table of schemas. This is the route module `books.lua`:

<!-- example: examples/bookshelf-validated/src/bookshelf/books.lua -->
```lua
-- The route module of the books: add, list (with a filter) and show.
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local problems = require("bookshelf.problems")
local schemas = require("bookshelf.schemas")

local books = {}

--- The route module of the books over a catalogue.
---@param shelf bookshelf.Store
---@return hecate.kernel.RouteModule
function books.routes(shelf)
  local routes = hecate.routes("books")

  routes:get("/books", {
    name = "books.list",
    summary = "Lists the books, filtered by author or year",
    parameters = { query = schemas.BookFilter },
    responses = { [200] = schemas.Books, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      return catalogue.list_books(shelf, assert(request.parameters.query))
    end,
  })

  routes:get("/books/{id}", {
    name = "books.show",
    summary = "Shows a book",
    parameters = { path = { id = schemas.BookId } },
    responses = { [200] = schemas.Book, [404] = hecate.problem.NotFound, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      return catalogue.find_book(shelf, assert(request.parameters.path).id)
    end,
  })

  routes:post("/books", {
    name = "books.create",
    summary = "Adds a book",
    content = { ["application/json"] = schemas.NewBook },
    responses = {
      [201] = schemas.Book,
      [409] = problems.DuplicateIsbn,
      [422] = hecate.problem.UnprocessableContent,
    },
    action = function(request)
      return hecate.respond(201, catalogue.add_book(shelf, assert(request.content)))
    end,
  })

  return routes
end

return books
```

The action receives `request.parameters.query` already converted and checked: `author_id` and `from_year` are integers
or `nil`, and `limit` is an integer, 20 when the client sent nothing. The route does not parse anything. The domain
(`catalogue.lua`) filters the books. It knows nothing about HTTP.

Run `hecate run tour/filter.lua` to see it work. It adds two authors and two books, then asks for lists.

<!-- example: examples/bookshelf-validated/tour/filter.lua -->
```lua
-- The filter of `GET /books`: a query string is text, the schemas make it
-- typed. Run it from the project directory: `hecate run tour/filter.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

reactor.run(function()
  local client = test.boot({ routes = bookshelf.routes() })
  client:post("/authors", { json = { name = "Frank Herbert" } })
  client:post("/authors", { json = { name = "Jane Austen" } })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1, year = 1965 },
  })
  client:post("/books", {
    json = { title = "Emma", isbn = "9780141439587", author_id = 2, year = 1815 },
  })

  -- No query string: every book, up to the default `limit` of 20.
  print(#client:get("/books"):read_json())
  -- Prints: 2

  -- `from_year=1900` is the text "1900": it becomes the integer 1900.
  local recent = client:get("/books?from_year=1900")
  print(pretty(recent:read_json()))
  -- Prints: [
  --   {
  --     "author_id": 1,
  --     "id": 1,
  --     "isbn": "9780441172719",
  --     "title": "Dune",
  --     "year": 1965
  --   }
  -- ]

  -- Filters combine, and `limit` caps the list.
  print(#client:get("/books?author_id=2&limit=1"):read_json())
  -- Prints: 1

  -- A text that is not a year, and a parameter nobody declared.
  local bad_year = client:get("/books?from_year=abc")
  print(bad_year.status, pretty(bad_year:read_json().errors))
  -- Prints: 422	[
  --   {
  --     "code": "coercion",
  --     "pointer": "/from_year",
  --     "source": "query"
  --   }
  -- ]
  local unknown = client:get("/books?colour=red")
  print(unknown.status, pretty(unknown:read_json().errors))
  -- Prints: 422	[
  --   {
  --     "code": "additional_properties",
  --     "pointer": "/colour",
  --     "source": "query"
  --   }
  -- ]
end)
```

Read the prints in order. Without a query string you get both books. With `from_year=1900` only Dune remains: the filter
is applied, and the books come back in the order they were added. Filters combine, and `limit` caps the list.

Then two refusals. `from_year=abc` cannot be converted to an integer: the violation has the code `coercion`, at the pointer
`/from_year`, and its `source` is `query`, so the client knows it was the query string and not the body. And `colour=red`
is a parameter that the route never declared: by default the application refuses it, with `additional_properties`,
instead of ignoring it silently. That default catches a mistyped parameter, which would otherwise return an unfiltered
list and look like a bug of the server. The configuration key `requests.inputs` set to `lax` ignores undeclared
parameters instead.

Undeclared header fields and cookies are never refused: they are dropped.

## 5. What the response says: shape what goes out

The same declaration shapes the answer. A route lists its `responses` by status, and what the action returns is
converted with the schema of that status. Two things follow.

First, only declared attributes leave the server. The `Book` schema has five properties. If your domain object later gets
a sixth, an internal flag or a password hash for example, it does not reach the client until you declare it in the
schema. This is the *representation* of the book, and the conversion is called `represent`.

Second, in the `development` and `test` environments the application also **validates the response**: an action that
returns a book without an `isbn` answers a `500`, and the log says which rule it broke, so you find the bug on your
machine and not in production. In `production` the check is off, because the code is the same one that you tested. The key is
`validate_responses`, and it follows the environment unless you set it.

## 6. The contract says the same

The schemas that refuse a bad book also describe it to every client. `tour/contract.lua` prints what the contract
tells about an ISBN:

<!-- example: examples/bookshelf-validated/tour/contract.lua -->
```lua
-- The schema that refuses a book also describes it to a client. Run it from
-- the project directory: `hecate run tour/contract.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local schemas = require("bookshelf.schemas")

-- `to_json_schema` gives the JSON Schema 2020-12 document of a schema: what
-- the contract tells a client about the `isbn` of a new book.
local emitted = schemas.NewBook:to_json_schema()
print(json.encode(emitted.properties.isbn, { pretty = true, canonical = true }))
-- Prints: {
--   "maxLength": 13,
--   "minLength": 13,
--   "pattern": "^97[89][0-9]+$",
--   "type": "string"
-- }

-- Which properties must a client send?
print(table.concat(emitted.required, " "))
-- Prints: author_id isbn title
```

Notice the pattern: the Lua pattern `^97[89]%d+$` became the regular expression `^97[89][0-9]+$`, which is what JSON
Schema and every OpenAPI tool read. The framework translates the subset of Lua patterns that has an exact equivalent
and refuses the rest, in the contract, instead of approximating (the exact list is in "Going deeper", below). The second
print shows that `year` is the only optional property. A mobile client generated from the contract will know the same
rules as the server, because both come from `schemas.lua`.

> [!NOTE] See more: publishing the contract
> `hecate contract export` writes this information for the whole API, and an application can serve it. [Serve and export
> the contract](serve-and-export-the-contract.md) shows both, and the lint that checks the document.

## Going further

- [Answer errors with problem details](map-domain-errors-to-problem-details.md): the next question. The ISBN is valid but
  already on the shelf: how do you answer that?
- [Configure an application](configure-an-application.md): `errors.expose_details`, `requests.inputs` and the other
  settings that change what the client sees, per environment.
- [Test an application](../start/test-an-application.md): test the refusals above with `test.boot`, and generate valid and
  invalid values from the same schemas.
- [Schemas and contracts](../discover/schemas-and-contracts.md): why a schema is a value, and what its limits are.
- [Schema keywords and formats](../../reference/schema-keywords-and-formats.md): every constructor, every option and every
  violation code.

## Going deeper

The rest of this page is for when the bookshelf needs more than plain objects.

### The four verbs of a schema

A schema has four verbs. `validate(value)` returns `true` and the value, or `false` and the list of violations.
`check(value)` is the raising form: it returns the value when it conforms, and otherwise raises a `ValidationError`
whose `context.violations` holds the same list. `coerce(text)` converts a text first, then validates: it is what
reads a query string. `build(content)` validates decoded JSON, then makes the instances of the classes that own a
schema. `coerce` and `build` do not raise: they return `true` and the result, or `false` and the violations.
`validate` never converts: `validate("3")` is `false` for an integer.

A `ValidationError` raised by your own code, by `check` in an action for example, is not about the request that came in:
the application answers `500`, not `422`. To answer a `422` from an action, return or raise
`hecate.problem.UnprocessableContent`.

### Patterns that cannot be emitted

`pattern` is a Lua pattern. Validation uses it as written, and the contract gets an ECMA-262 regular expression.

<!-- example: packages/schema/examples/hecate.schema.string.lua -->
```lua
-- `format` checks well-known string formats. `pattern` is a Lua pattern,
-- translated to an ECMA-262 regular expression when the schema is emitted.
local schema = require("hecate.schema")

print((schema.string({ format = "email" }):validate("ada@example.org")))
-- Prints: true

local sku = schema.string({ pattern = "^%u%u%-%d+$" })
print((sku:validate("AB-42")), (sku:validate("ab-42")))
-- Prints: true	false
print(sku:to_json_schema().pattern)
-- Prints: ^[A-Z][A-Z]-[0-9]+$

-- A pattern that cannot be translated exactly is refused when emitting, never
-- approximated: `%b` and `%f`, and any non-ASCII byte.
for _, pattern in ipairs({ "%bxy", "%f[%w]", "caf\u{e9}" }) do
  local refused = schema.string({ pattern = pattern })
  print((pcall(refused.to_json_schema, refused)))
end
-- Prints: false
-- false
-- false

-- A `logger` reports the pattern at declaration instead.
schema.string({ pattern = "%bxy", logger = { warning = function(_, message) print(message) end } })
-- Prints: schema: pattern "%bxy" cannot be emitted: %b has no exact translation
```

`format` checks a well-known format: `uuid`, `date`, `date-time`, `email`, `ipv4` or `uri`. Lua patterns can
backtrack, so anchor them with `^` and `$` and declare `max_length`: without it, a string longer than 65536 bytes is not
matched and gets a `pattern` violation with `context.reason` set to `too_long_for_pattern`. A malformed pattern such as
`ab%` is refused when you declare it. The refused constructs are `%b`, `%f`, the position capture `()`, any non-ASCII
byte and a complemented class inside a set (`[%W]`). A schema with such a pattern still validates in Lua, but
`to_json_schema()` raises an `ArgumentError` that says how to rewrite it: use sets, classes, `format`, `min_length` or
`enum`. To be told at declaration instead, pass a `logger`, any object with a `warning(message, fields)` method. The
subset is in
[the specification](https://github.com/hecate-framework/hecate/blob/main/docs/architecture/schemas-and-contracts.md#the-pattern-option).

### Numbers and decimals

`multiple_of` takes a whole-number divisor greater than zero. A fractional divisor such as `0.01` is refused at
declaration: binary floats cannot express a decimal step, so `19.99` would be rejected while a validator with decimal
arithmetic accepts it, and the contract and the validator would disagree. To limit decimal places, use an integer in
[minor units](../../reference/glossary.md#types-and-validation) (cents), the right model for money, or a string with a
`pattern`.

<!-- example: packages/schema/examples/hecate.schema.integer.lua -->
```lua
-- `multiple_of` takes a whole-number divisor. For decimal places, use minor
-- units or a string.
local schema = require("hecate.schema")

local lots = schema.integer({ multiple_of = 5 })
print((lots:validate(15)), (lots:validate(16)))
-- Prints: true	false

-- A fractional divisor is refused at declaration: binary floats cannot
-- express a decimal step.
local declared, err = pcall(schema.number, { multiple_of = 0.01 })
print(declared, tostring(err):match("ArgumentError: ([^;]+)"))
-- Prints: false	schema: number: option multiple_of must be a whole number

-- First alternative: an integer in minor units, here cents (1999 is 19.99).
local cents = schema.integer({ minimum = 0 })
print((cents:validate(1999)))
-- Prints: true

-- Second alternative: a string with exactly two decimals.
local price = schema.string({ pattern = "^%d+%.%d%d$" })
print((price:validate("19.99")), (price:validate("19.9")))
-- Prints: true	false
```

### Give a class its schema

An application class can own the schema of its instances. That schema is a
[class-bound schema](../../reference/glossary.md#types-and-validation): the class owns its name, and `build` makes
instances of the class instead of plain tables. To bind one, declare the
[interface](../../reference/glossary.md#object-model-and-architecture) `schema.Representable` in the options of the
class, write the class-level function `schema()` that returns the schema, and use `schema.of(Class)` wherever the class
is a part of another schema.

<!-- example: packages/schema/examples/hecate.schema.of.lua -->
```lua
-- A class owns the schema of its instances: the interface
-- `schema.Representable` requires a class-level `schema()`, and
-- `schema.of(Class)` uses the class wherever it is a part of another schema.
local core = require("hecate.core")
local schema = require("hecate.schema")

local Representable = schema.Representable

local Address = core.class("Address", nil, { implements = { Representable } })
function Address.schema()
  return schema.object({ street = schema.string(), city = schema.string() })
end
core.finalise(Address)

local User = core.class("User", nil, { implements = { Representable } })
function User.schema()
  return schema.object({ name = schema.string(), address = schema.of(Address) })
end
core.finalise(User)

-- A class that declares the interface without `schema()` cannot be finalised.
local Incomplete = core.class("Incomplete", nil, { implements = { Representable } })
print((pcall(core.finalise, Incomplete)))
-- Prints: false

-- `schema.of` refuses a class that does not declare the interface, even when
-- it has a `schema` function.
local Plain = core.class("Plain")
function Plain.schema() return schema.object({}) end
core.finalise(Plain)
print((pcall(schema.of, Plain)))
-- Prints: false

local ok, user = schema.of(User):build({ name = "Ada", address = { street = "1 Main St", city = "Paris" } })
print(ok, core.is_instance_of(user, User), core.is_instance_of(user.address, Address))
-- Prints: true	true	true

-- The emission names each class once, in `$defs`, and refers to it.
local document = schema.of(User):to_json_schema()
print(document["$ref"], document["$defs"].User.properties.address["$ref"])
-- Prints: #/$defs/User	#/$defs/Address
```

Declaring the interface is mandatory: `finalise` raises a `ConformanceError` for a class that declares it without a
`schema` function, and `schema.of` refuses a class that does not declare it, with an `ArgumentError`. The emission puts
the definition once in the root `$defs` under the name of the class, and uses a `$ref` at each use. Classes may refer to
each other or to themselves.

`build(content, { method })` validates decoded JSON, then makes the instance of each class-bound part, in properties,
arrays, maps and unions. The `init` of the class is not called. An absent attribute, or an explicit `null`, is `nil` in
the instance. The instances of a `value_class` are built frozen. `method` is `"POST"` or `"PUT"` (strict, the default) or
`"PATCH"`.

`build(texts, { coerce = true })` converts the texts of a query string with the rules of `coerce` and builds the instance
in one call. Defaults apply once, in the conversion, and never for a PATCH. `coerce` must be a boolean.

<!-- example: packages/schema/examples/hecate.schema.Schema.build.lua -->
```lua
-- Build an instance of a class from the texts of a query string: convert,
-- validate, apply defaults.
local core = require("hecate.core")
local schema = require("hecate.schema")

local Filter = core.class("Filter", nil, { implements = { schema.Representable } })
function Filter.schema()
  return schema.object({
    status = schema.default(schema.string(), "open"),
    limit = schema.default(schema.integer({ minimum = 1, maximum = 100 }), 20),
    tags = schema.optional(schema.array(schema.string())),
    archived = schema.optional(schema.boolean()),
  })
end
core.finalise(Filter)

local filters = schema.of(Filter)

-- Every value of a query string is a text: `coerce = true` converts it
-- before building.
local _, filter = filters:build({ limit = "5", tags = "a,b", archived = "true" }, { coerce = true })
print(core.is_instance_of(filter, Filter), filter.status, filter.limit, #filter.tags, filter.archived)
-- Prints: true	open	5	2	true
print(schema.sent(filter, "limit"), schema.sent(filter, "status"))
-- Prints: true	false

-- A text that cannot be converted is a violation with the path of the
-- parameter.
local ok, violations = filters:build({ limit = "many" }, { coerce = true })
print(ok, violations[1].path, violations[1].code)
-- Prints: false	/limit	coercion
```

### Defaults, and the difference between unchanged and cleared

`schema.default(inner, value)` gives an absent property a fresh deep copy of the default, so no table is shared between
requests and the content you passed is never modified. The default must conform to `inner`, which is checked at
declaration. An explicit `null` stays `null` and never takes the default, and `validate` never supplies a value.

In a PATCH, an absent attribute means unchanged and an explicit `null` means cleared. Both leave the attribute `nil` in
the instance. The [presence set](../../reference/glossary.md#types-and-validation), the names of the attributes that were
in the content, tells them apart: read it with `schema.sent(instance, name)`. It is true when the attribute was in the
content, `null` included, and false for an attribute filled by a default or for a value that `build` did not make. A
PATCH relaxes only the required properties of the top-level object: nested objects stay strict, and a `null` fails
unless the property is `nullable`.

<!-- example: packages/schema/examples/hecate.schema.sent.lua -->
```lua
-- For a PATCH, `schema.sent` tells an attribute left unchanged from one that
-- was cleared.
local core = require("hecate.core")
local json = require("hecate.json")
local schema = require("hecate.schema")

local Profile = core.class("Profile", nil, { implements = { schema.Representable } })
function Profile.schema()
  return schema.object({
    name = schema.string(),
    bio = schema.optional(schema.nullable(schema.string())),
  })
end
core.finalise(Profile)

local profiles = schema.of(Profile)

-- The attribute is absent: unchanged.
local _, unchanged = profiles:build({ name = "Ada" }, { method = "PATCH" })
print(unchanged.bio, schema.sent(unchanged, "bio"))
-- Prints: nil	false

-- The attribute is an explicit null: cleared. Both leave `bio` nil.
local _, cleared = profiles:build({ bio = json.null }, { method = "PATCH" })
print(cleared.bio, schema.sent(cleared, "bio"), schema.sent(cleared, "name"))
-- Prints: nil	true	false

-- A PATCH relaxes the required properties of the top-level object only.
print((profiles:build({}, { method = "POST" })))
-- Prints: false
print((profiles:build({}, { method = "PATCH" })))
-- Prints: true

-- A value that `build` did not make has sent nothing, and `sent` does not
-- raise.
print(schema.sent({ name = "Ada" }, "name"))
-- Prints: false
```

### Represent an instance

[`represent`](../../reference/glossary.md#types-and-validation) is the other direction of `build`: it turns an instance
into the plain values that `json.encode` can write, its
[representation](../../reference/glossary.md#types-and-validation). A class-bound part becomes a plain table of the
attributes its schema declares, and only those, so a `password` that the schema does not declare never appears.

<!-- example: packages/schema/examples/hecate.schema.Schema.represent.lua -->
```lua
-- Represent an instance for a response: declared attributes only, enumeration
-- members as names, then encode.
local core = require("hecate.core")
local json = require("hecate.json")
local schema = require("hecate.schema")

local Status = core.enumeration("AccountStatus", { "active", "disabled" })

local Account = core.class("Account", nil, { implements = { schema.Representable } })
function Account.schema()
  return schema.object({
    name = schema.string(),
    status = schema.enumeration(Status),
    tags = schema.array(schema.string()),
  })
end
core.finalise(Account)

local accounts = schema.of(Account)
local _, account = accounts:build({ name = "Ada", status = "active", tags = {} })
-- Not declared by the schema: it never reaches the response.
account.password = "secret"

local plain = accounts:represent(account)
print(plain.status, plain.password, core.is_instance_of(plain, Account))
-- Prints: active	nil	false
print(json.encode(plain.tags), json.encode(plain.name))
-- Prints: []	"Ada"

-- A cycle in the object graph ends with an error that names the limit,
-- instead of a hang.
local Node = core.class("Node", nil, { implements = { schema.Representable } })
function Node.schema() return schema.object({ next = schema.optional(schema.of(Node)) }) end
core.finalise(Node)

local node = core.allocate(Node)
node.next = node
local ok, err = pcall(schema.of(Node).represent, schema.of(Node), node)
print(ok, err.context.violations[1].code)
-- Prints: false	depth_limit
```

The conversion follows the schema. A member of a `core` enumeration becomes its name. Nested parts, arrays, maps, unions
and tagged unions convert recursively. An empty array still encodes as `[]` and an empty map as `{}`. An absent
attribute is omitted, `json.null` stays null, and a default is never applied. An attribute that was sent as `null` comes
back as `null`, so the content round-trips. `represent` does not validate: it trusts the value, because a response that
does not conform is a bug of the server. The one exception is a union, which uses the alternative that accepts the
value and raises `ValidationError` when none does. A cycle raises a `ValidationError` with the code `depth_limit`.

### Maps and enumerations

A `map` has string keys that are not known in advance and one schema for all the values; `min_properties` and
`max_properties` bound its size. It takes no key schema, because JSON object keys are always strings.

<!-- example: packages/schema/examples/hecate.schema.map.lua -->
```lua
-- A map has string keys that are not declared in advance, and one schema for
-- every value.
local schema = require("hecate.schema")

local stock = schema.map(schema.integer({ minimum = 0 }), { max_properties = 2 })

print((stock:validate({ apples = 3, pears = 0 })))
-- Prints: true

local _, violations = stock:validate({ apples = -1 })
local violation = assert(violations)[1]
print(violation.path, violation.code)
-- Prints: /apples	minimum

_, violations = stock:validate({ apples = 1, pears = 2, plums = 3 })
violation = assert(violations)[1]
print(violation.path == "", violation.code)
-- Prints: true	max_properties

-- The emission is an object whose `additionalProperties` is the schema of the
-- values.
print(stock:to_json_schema().additionalProperties.type)
-- Prints: integer
```

`schema.enumeration` also takes an [enumeration](../../reference/glossary.md#object-model-and-architecture) of
`hecate.core`, a closed set of named values. Its JSON form is the name of a member. `validate` and `coerce` accept exactly
the names, never a member object. `build` replaces a name by the member, also inside objects, arrays and maps. A default
is given as a name.

<!-- example: packages/schema/examples/hecate.schema.enumeration.lua -->
```lua
-- An enumeration of `core` is represented in JSON by the name of its members.
local core = require("hecate.core")
local schema = require("hecate.schema")

local Status = core.enumeration("Status", { "active", "disabled", "pending" })
local account = schema.object({ status = schema.enumeration(Status) })

print((account:validate({ status = "active" })))
-- Prints: true

-- Only the names are accepted, never the member itself.
local _, violations = account:validate({ status = "Active" })
local violation = assert(violations)[1]
print(violation.path, violation.code, table.concat(assert(violation.context).values, " "))
-- Prints: /status	enum	active disabled pending

-- `build` replaces the name by the member.
local _, built = account:build({ status = "disabled" })
print(built.status == Status.disabled)
-- Prints: true

local emitted = account:to_json_schema().properties.status
print(emitted.type, #emitted.enum)
-- Prints: string	3
```

### Sum types: `tagged_union` and `union`

A [sum type](../../reference/glossary.md#types-and-validation) is a value that is exactly one of several variants. When
the variants differ by a property that holds a constant (a `type` or `kind` field), declare a `tagged_union`: the
validator reads the tag once and validates only the selected variant. A violation inside the variant keeps its own path.
A missing tag is a `required` violation at the tag property, and an unknown or non-string tag is a `tagged_union`
violation that lists the variants in `context.values`.

<!-- example: packages/schema/examples/hecate.schema.tagged_union.lua -->
```lua
-- A tagged union reads the tag once and validates only the selected variant.
local schema = require("hecate.schema")

local shape = schema.tagged_union("kind", {
  circle = schema.object({ radius = schema.number({ exclusive_minimum = 0 }) }),
  rectangle = schema.object({ width = schema.number(), height = schema.number() }),
})

print((shape:validate({ kind = "circle", radius = 2 })))
-- Prints: true

-- The violations are those of the selected variant, at the path of the
-- offending value.
local _, violations = shape:validate({ kind = "circle", radius = -1 })
local violation = assert(violations)[1]
print(violation.path, violation.code)
-- Prints: /radius	exclusive_minimum

-- An unknown tag lists the variants; a missing tag is a missing property.
_, violations = shape:validate({ kind = "triangle" })
violation = assert(violations)[1]
print(violation.path, violation.code, table.concat(assert(violation.context).values, " "))
-- Prints: /kind	tagged_union	circle rectangle
_, violations = shape:validate({ radius = 2 })
violation = assert(violations)[1]
print(violation.path, violation.code)
-- Prints: /kind	required

-- The emission is a `oneOf` of the variants, each with the tag as a constant.
print(#shape:to_json_schema().oneOf)
-- Prints: 2
```

Otherwise use `union`. A union never accepts null on its own: `nullable` is the only way for a property to accept
`json.null`, so wrap the union, as `nullable(union(...))`. `schema.union` refuses at declaration, with an
`ArgumentError`, every alternative that accepts null (`schema.null()`, a `nullable` schema, `schema.literal(json.null)`,
an enumeration containing `json.null`), also under `named`, `optional` or `default`. `schema.any()` is not refused: it
accepts every value, null included, as an explicit choice.

<!-- example: packages/schema/examples/hecate.schema.union.lua -->
```lua
-- A union never accepts null on its own: `nullable` is the only way for a
-- property to accept null.
local json = require("hecate.json")
local schema = require("hecate.schema")

local plain = schema.union({ schema.string(), schema.integer() })
print((plain:validate(json.null)))
-- Prints: false

-- A `null` or `nullable` alternative is refused at declaration, with a hint.
local ok, err = pcall(schema.union, { schema.string(), schema.null() })
print(ok, (err --[[@as table]]).code)
-- Prints: false	hecate.core.ArgumentError

-- Wrap the union instead.
local identifier = schema.nullable(plain)
print((identifier:validate(json.null)), (identifier:validate("a1")), (identifier:validate(true)))
-- Prints: true	true	false

-- `any` is different: it accepts every value, null included, by an explicit
-- choice.
print((schema.union({ schema.string(), schema.any() }):validate(json.null)))
-- Prints: true
```

A `union` decides each alternative in turn, in [fail-fast mode](../../reference/glossary.md#types-and-validation): it
stops at the first violation and checks literal properties first, and it remembers its answer for each table of the
content during one call. The work is proportional to the tables times the unions. As a backstop, a call that needs more
than 1,000,000 steps ends with a `complexity_limit` violation at the path where it stopped. A failed `union` reports the
violations of its alternatives in `context.alternatives`, at the outermost union only.

### Name a schema

A schema that has neither a class nor a call to `named` is inlined in the contract and never receives a name. For an
inline schema, `schema.named("User", definition)` is the explicit opt-in: it validates and coerces like `definition`, and
the emission names it as it names a class. A name is made of letters, digits, `_`, `.` and `-`. Two different definitions
under one name in one emission raise an `ArgumentError` that names the collision and where each definition comes from, a
class or `named`; equal definitions share one definition.

### See also

- [Encode and decode JSON](../handle-real-traffic/encode-and-decode-json.md): the codec that `represent` feeds.
