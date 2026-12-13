---
description: Grow the bookshelf's routes with prefixes and a nested resource, learn which route wins when several fit, what a client reads when none does (404 and 405), how to build URLs from route names, and which mistakes hecate refuses at boot.
order: 1
---

# Route requests

*A request arrives, `GET /books/42`. How does hecate decide which code answers it, and what does the client read when no code does?*

Until now every route of the bookshelf was a single line: a method, a path, a function. The API is about to grow. Books
get a cover and an export, authors get their own books. Paths start to overlap: `/books/export` and `/books/{id}` both
fit `GET /books/export`. This page explains how hecate picks one, and how you organise a growing list of routes. The
code is the project `examples/bookshelf-traffic`, which continues the project of
[Validate input with schemas](../make-it-serious/validate-with-schemas.md).

## What routing decides

Routing answers one question: *which route serves this method and this path?* It takes no other input. It does not look
at the body, it does not validate anything and it calls no code of yours. It only chooses.

```mermaid
flowchart TD
    R["GET /books/42"] --> T["router<br/>compiled once, at boot"]
    T -->|"a route fits"| M["200: the route<br/>and its parameters"]
    T -->|"the path exists,<br/>not this method"| N["405 and Allow"]
    T -->|"no path fits"| X["404"]
    T -->|"the path is unreadable"| B["400"]
    M --> A["the kernel runs the action"]
```

The vocabulary is small. A **route** is a method, a path and a name, plus what the kernel needs to serve it. The
**path** of a route is a [path template](../../reference/glossary.md#http): literal segments, and parameters between
braces such as `/books/{id}`. The list of all the routes of an application is its
[route table](../../reference/glossary.md#http). The
[action](../../reference/glossary.md#object-model-and-architecture) is the function that serves a matched route.

The package `hecate.router` does the choosing. You rarely call it yourself: you declare routes, and the application
compiles them into a radix tree when it boots. A radix tree is a tree of path segments, so that finding a route costs
one table access per segment, however many routes there are. It is compiled once and never changes. A mistake in the
table is found at boot, before the first request.

## Declare routes that grow: prefixes and nesting

A route module is created with `hecate.routes(name)`. Its option `prefix` is put in front of the path of every route it
declares, so a module that is all about `/authors` does not repeat the word. The path `"/"` stands for the prefix
itself.

This is the authors module of the bookshelf, which now has four routes. The last one is a **nested resource**: the books
of one author live under the path of the author.

<!-- example: examples/bookshelf-traffic/src/bookshelf/authors.lua -->
```lua
-- The route module of the authors, under the prefix `/authors`: add, list,
-- show, and the books of one author (a nested resource).
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")

local authors = {}

--- The route module of the authors over a catalogue.
---@param shelf traffic.Store
---@param protect hecate.kernel.Filter  the filter of the routes that write
---@return hecate.kernel.RouteModule
function authors.routes(shelf, protect)
  local routes = hecate.routes("authors", { prefix = "/authors" })

  routes:get("/", {
    name = "authors.list",
    summary = "Lists the authors",
    responses = { [200] = schemas.Authors },
    action = function() return shelf.authors end,
  })

  routes:post("/", {
    name = "authors.create",
    summary = "Adds an author",
    content = { ["application/json"] = schemas.NewAuthor },
    responses = { [201] = schemas.Author, [422] = hecate.problem.UnprocessableContent },
    filters = { protect },
    action = function(request)
      return hecate.respond(201, catalogue.add_author(shelf, assert(request.content).name))
    end,
  })

  -- The same resource from a plain HTML form (urlencoded).
  routes:post("/form", {
    name = "authors.create_from_form",
    summary = "Adds an author from an HTML form",
    responses = {
      [201] = schemas.Author,
      [400] = hecate.problem.BadRequest,
      [415] = hecate.problem.UnsupportedMediaType,
      [422] = hecate.problem.UnprocessableContent,
    },
    filters = { protect },
    action = function(request)
      local name = request:read_form({ max_pairs = 10 }):get("name")
      local ok, violations = schemas.NewAuthor:validate({ name = name })
      if not ok then
        local first = assert(violations)[1]
        return hecate.problem.UnprocessableContent({
          detail = "The form field `name` is not valid: " .. first.code .. ".",
        })
      end
      return hecate.respond(201, catalogue.add_author(shelf, assert(name)))
    end,
  })

  routes:get("/{id}", {
    name = "authors.show",
    summary = "Shows an author",
    parameters = { path = { id = schemas.AuthorId } },
    responses = { [200] = schemas.Author, [404] = hecate.problem.NotFound },
    action = function(request)
      return catalogue.find_author(shelf, assert(request.parameters.path).id)
    end,
  })

  -- A nested resource: the books of one author.
  routes:get("/{id}/books", {
    name = "authors.books",
    summary = "Lists the books of an author",
    parameters = { path = { id = schemas.AuthorId } },
    responses = { [200] = schemas.Books, [404] = hecate.problem.NotFound },
    action = function(request)
      local id = assert(request.parameters.path).id
      if not shelf.authors[id] then return catalogue.find_author(shelf, id) end
      return catalogue.list_books(shelf, { author_id = id, limit = 100 })
    end,
  })

  return routes
end

return authors
```

Four things to notice.

- Every route has a `name`, and the name is mandatory. A route has no automatic name, because the name is its public
  identity: it is what you use to build the URL (see "Build URLs from route names" below), and it becomes the `operationId` of the contract.
- A path parameter is declared in `parameters.path` with a schema, as in the previous part. The router binds the text
  of the segment, and the kernel converts it to an integer before your action runs.
- The prefix `/authors` is part of the full path. `authors.books` is `GET /authors/{id}/books`.
- A module has a name for diagnostics and no other role. Its prefix is the only thing it adds to its routes.

> [!NOTE] See more: two ways to declare routes
> A route module is the light style. The other one is a [controller](../../reference/glossary.md#object-model-and-architecture),
> a class whose methods are actions, with its own `prefix`. Both produce the same route table.
> [Build an application with feature modules](../make-it-serious/build-an-application.md) shows controllers and how
> the kernel groups routes into feature modules.

## See the route table and ask the router

The script `tour/routes.lua` boots the bookshelf and prints what the application declared, then asks the router which
route serves some requests. Run it from the project directory with `hecate run tour/routes.lua`.

<!-- example: examples/bookshelf-traffic/tour/routes.lua -->
```lua
-- How the bookshelf routes requests: the route table, which route wins, the
-- 404 and 405 answers, and URLs built from route names. Run it from the
-- project directory: `hecate run tour/routes.lua`.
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
  local client, application = test.boot(bookshelf.options())
  local router = assert(application.router)

  -- The route table: what the application declared, compiled at boot.
  for _, route in ipairs(assert(application.entries)) do
    print(("%-6s %-22s %s"):format(route.method, route.path, route.name))
    -- Prints: GET    /health                health.check
    -- GET    /me                    me.show
    -- GET    /authors               authors.list
    -- POST   /authors               authors.create
    -- POST   /authors/form          authors.create_from_form
    -- GET    /authors/{id}          authors.show
    -- GET    /authors/{id}/books    authors.books
    -- GET    /books                 books.list
    -- POST   /books                 books.create
    -- GET    /books/{id}            books.show
    -- GET    /books/export          books.export
    -- POST   /books/import          books.import
    -- PUT    /books/{id}/cover      books.cover.put
    -- GET    /books/{id}/cover      books.cover.get
    -- GET    /books/{id}/details    books.details
  end

  -- Which route serves a request? The router answers with a match.
  local function which(method, path)
    local match = router:match(method, path)
    if match.status == 200 then
      return ("%s %s -> %s %s"):format(method, path, match.route.name, json.encode(match.parameters, { canonical = true }))
    end
    return ("%s %s -> %d %s"):format(method, path, match.status, match.allow and table.concat(match.allow, ", ") or "-")
  end
  print(which("GET", "/books/export"))
  -- Prints: GET /books/export -> books.export {}
  print(which("GET", "/books/42"))
  -- Prints: GET /books/42 -> books.show {"id":"42"}
  print(which("GET", "/books/42/cover"))
  -- Prints: GET /books/42/cover -> books.cover.get {"id":"42"}
  print(which("DELETE", "/books/42"))
  -- Prints: DELETE /books/42 -> 405 GET, HEAD, OPTIONS
  print(which("GET", "/shelves"))
  -- Prints: GET /shelves -> 404 -

  -- The same answers, as a client sees them.
  local missing = client:get("/shelves")
  print(missing.status, pretty(missing:read_json()))
  -- Prints: 404	{
  --   "detail": "No resource matches the request target.",
  --   "status": 404,
  --   "title": "Not Found",
  --   "type": "about:blank"
  -- }
  local refused = client:delete("/books/42")
  print(refused.status, refused.fields:get("Allow"))
  -- Prints: 405	GET, HEAD, OPTIONS
  local options = client:options("/books/42")
  print(options.status, options.fields:get("Allow"))
  -- Prints: 204	GET, HEAD, OPTIONS

  -- Reverse routing: the path of a named route.
  print(router:url_for("authors.books", { id = 2 }))
  -- Prints: /authors/2/books
  print(router:url_for("books.cover.get", { id = 7 }))
  -- Prints: /books/7/cover
end)
```

Read the table first. It is the application's routes, in the order of the modules that declared them. Each line is a
method, the full path with its prefix and its name. You can give this table to a documentation tool or to the contract
generator: it is data, not code.

Then the matches. `GET /books/export` is served by `books.export` with no parameters, although `/books/{id}` would fit
too. `GET /books/42` is served by `books.show`, and the parameter `id` is the text `"42"`: the router binds text, and the
integer comes later, from the schema. `GET /books/42/cover` finds the longer route.

### Which route wins

When several routes could serve a path, the router prefers, segment by segment:

1. a literal segment (`export`);
2. a parameter with literal text around it, the longer text first (`{name}.json`);
3. a plain parameter (`{id}`);
4. a wildcard (`{path...}`, described below).

When the preferred branch has no route for the method, the router goes back to a branch of lower precedence. So the
order in which you declare routes never matters, and `/books/export` needs no special care. Two routes that could match
the same path with no winner, such as `/users/{id}` and `/users/{user}`, are refused at boot (see "Mistakes found at boot").

## Path templates

A segment of a template is one of three kinds. The templates are a subset of RFC 6570, level 1.

- **Literal.** `/books` is a literal path. Literal segments are case-sensitive and may hold percent-encoded bytes.
- **Parameter.** `{id}` binds one non-empty segment. Literal text may surround it inside the segment:
  `/files/{name}.json` binds `name` to `data` for `/files/data.json`. A segment holds one expression only, so `{a}-{b}`
  is refused.
- **Wildcard.** `{path...}`, as the last segment, binds the rest of the path (at least one segment) as one string. The
  `/` it holds separate the segments. The notation `...` is the router's own, it is not in RFC 6570.

A literal segment costs one table access whatever the number of routes. The parameters with literal text at one position
are tried one by one, so their cost grows with their number at that position.

## What the client reads when nothing fits

The first answers a client meets are not from your code. The last part of the script shows them.

A path that no route has is a **404**. A path that exists, but not for this method, is a **405**, and it carries an
`Allow` field that lists the methods that would work (RFC 9110 section 10.2.1). Both are problem details: the media type
is `application/problem+json` and the body says nothing about the inside of the application.

Notice the `Allow` of the 405: `GET, HEAD, OPTIONS`, although `/books/{id}` declares only `GET`. The router answers two
methods for you.

- `HEAD` is served by the `GET` route: same answer, no content. Declare a `HEAD` route to take over, or set
  `automatic_head = false`.
- `OPTIONS` is answered with `204` and `Allow`, which is what the last request of the script printed. Declare an
  `OPTIONS` route to take over, or set `automatic_options = false`: the answer is then a 405.

Here is the whole list of what the router can say.

| Status | Meaning |
|---|---|
| 200 | a route serves the request |
| 204 | the automatic answer to `OPTIONS`, with `Allow` |
| 400 | the path cannot be read |
| 404 | no route has this path |
| 405 | the path exists, not for this method, with `Allow` |

A trailing slash does not change the route: by default `/books` and `/books/` are the same path, and two routes that
differ only by that slash are refused as ambiguous. The option `strict_trailing_slash = true` makes them two paths, as
RFC 3986 has it. In both modes the router never redirects: one path, one answer.

## Build URLs from route names

A client has to be told where things are. If the paths are written in several places, one rename breaks them. Ask the
router instead: `router:url_for(name, parameters)` builds the path of a named route. The values are percent-encoded, and
a wildcard keeps its slashes. The last two prints of the script show it: the path of the books of author 2, and the
cover of book 7.

`url_for` raises an `ArgumentError` for an unknown name, a missing or an unknown parameter, and for a value that no
request could carry: empty, a NUL byte, or a value that would make the segment `.` or `..`.

For documentation and tools, `router:list_routes()` lists the declared routes in order and `router:route_by_name(name)` finds one by
name. In an application, the router is `application.router`, and `application.entries` holds the route entries the
kernel built, which is what the script printed.

## Mistakes found at boot

A route table that the router refuses raises `router.RouteTableError`, a `ConfigurationError`, when the application
boots, so you never serve with a broken table. Its context says why (`context.reason`), where (`context.index`) and, for
a conflict, with which other route (`context.other_index`). The reasons:

- `invalid_route`: not a table, no method or path, a bad name.
- `invalid_method`: not a method token, an empty list, a repeated method.
- `invalid_template`: a template the grammar refuses (`context.template_reason` says why).
- `duplicate_name`: two routes with one name.
- `ambiguous_route`: two routes that serve the same method for the same paths with no winner, for example `/users/{id}`
  and `/users/{user}`, or `/f/a{x}` and `/f/{y}b`.

`/books/export` and `/books/{id}` are not ambiguous: the literal segment wins. The routes `/f/a{x}` and `/f/b{x}` are
not either, because no segment can fit both.

## How the path of a request is read

The path a request carries is raw: as the client wrote it. The router decodes each segment on its own, and resolves
[dot segments](../../reference/glossary.md#http) (`.` and `..`) before it matches, as RFC 3986 asks. This matters
because a path is where attacks hide.

<!-- example: packages/router/examples/hecate.router.path.lua -->
```lua
-- The router reads the raw path of a request: each segment is decoded on its
-- own and dot segments are resolved first.
local router = require("hecate.router")

local routes = router.Router({
  { method = "GET", path = "/files/{name}", name = "file" },
  { method = "GET", path = "/docs/{topic}/index", name = "index" },
})

-- An encoded slash is data: it does not split the segment.
print(routes:match("GET", "/files/reports%2F2026.pdf").parameters.name)
-- Prints: reports/2026.pdf

-- Dot segments never climb above the root and are resolved before matching.
print(routes:match("GET", "/docs/x/../y/./index").parameters.topic)
-- Prints: y
print(routes:match("GET", "/../../files/a").parameters.name)
-- Prints: a

-- A path that cannot be read is a 400, not a 404.
local bad = routes:match("GET", "/files/%zz")
print(bad.status, bad.reason)
-- Prints: 400	malformed_percent_encoding
```

Notice what each line shows.

- `%2F` stays inside its segment: an encoded slash is data, not a separator. A wildcard even refuses a segment whose
  decoded text holds a `/`, so `..%2F..%2Fsecret` never reaches an action as `../../secret`.
- Dot segments are resolved, and never climb above the root: `/../../files/a` is `/files/a`. `%2E` is a dot too.
- Empty segments are kept: `/a//b` does not match `/a/{x}/b`.
- The segments the router used are on the match (`match.segments`), and the kernel gives them to the action as `request.segments`. Test those, never the raw `request.path`: `/%61dmin/x` and `/admin/x` are the same path to the router, and a check on the raw text would tell them apart. They are decoded once: do not decode them again, or `%2541` becomes `A`.
- A path that cannot be read is a 400, not a 404: a malformed percent sequence, an encoded NUL byte, or a path that does
  not start with `/`.

## Use the router alone

You can use `hecate.router` without the kernel, for a tool or a test. It depends on `hecate.core` only and needs no
native module. A route is a table with a method (or a list), a path and a name.

<!-- example: packages/router/examples/hecate.router.Router.lua -->
```lua
-- Declare routes as data, compile them once, match requests and build URLs
-- from route names.
local router = require("hecate.router")

local routes = router.Router({
  { method = "GET", path = "/users", name = "users.list" },
  { method = "GET", path = "/users/{id}", name = "users.show" },
  { method = "DELETE", path = "/users/{id}", name = "users.delete" },
  { method = "GET", path = "/users/me", name = "users.me" },
  { method = "GET", path = "/static/{path...}", name = "static" },
})

-- A match carries the route and its parameters, or the status to answer.
local function show(method, path)
  local match = routes:match(method, path)
  if match.status == 200 then
    return method, path, match.route.name, match.parameters.id or match.parameters.path or "-"
  end
  return method, path, match.status, match.allow and table.concat(match.allow, ", ") or "-"
end

print(show("GET", "/users/42"))
-- Prints: GET	/users/42	users.show	42
print(show("GET", "/users/me"))
-- Prints: GET	/users/me	users.me	-
print(show("DELETE", "/users/me"))
-- Prints: DELETE	/users/me	users.delete	me
print(show("POST", "/users/42"))
-- Prints: POST	/users/42	405	DELETE, GET, HEAD, OPTIONS
print(show("GET", "/static/css/site.css"))
-- Prints: GET	/static/css/site.css	static	css/site.css
print(show("GET", "/nothing"))
-- Prints: GET	/nothing	404	-
print(routes:url_for("users.show", { id = "Ada Lovelace" }))
-- Prints: /users/Ada%20Lovelace
```

Notice the `405` line: `Allow` lists `DELETE, GET, HEAD, OPTIONS` for `/users/42`, and `/users/me` is a literal that
wins over `{id}` for `GET` but not for `DELETE`, where the router goes back to the parameter.

## Differences from the standards and from common expectations

The router follows RFC 6570 (templates), RFC 3986 (paths) and RFC 9110 (methods and `Allow`). Where it does not, the gap
is listed here with its reason. Only a reason of security or of major performance justifies a gap.

- **RFC 6570 levels 2 to 4.** Only level 1 expressions: no `{+path}`, `{/path*}`, `{?query}`, no modifiers. Matching a
  request back to a template is not defined by RFC 6570, and the query is not part of a route (the schemas validate it).
  Level 1 is what a radix tree can match without ambiguity.
- **Several expressions in one segment.** `{a}-{b}` is refused at boot (`invalid_template`, with `template_reason`
  `mixed_segment`). The split of `x-y-z` between `a` and `b` is ambiguous, and a matcher that tries every split costs
  more than a table access per segment.
- **Wildcard.** `{path...}` is the router's own notation, in the last segment only, for one or more non-empty segments.
  RFC 6570 has no notation for several segments. Under `strict_trailing_slash = true` it does not match a path that ends
  with a slash, because that ends with an empty segment.
- **Empty value.** `{id}` never matches an empty segment. RFC 6570 allows an empty expansion, but an empty identifier is
  not a value users expect a route to bind, and an empty segment is a classic way to confuse path checks (security).
- **Encoded slash in a wildcard.** A wildcard refuses a segment whose decoded text holds `/`; `{id}` accepts it. RFC 3986
  says `%2F` is data. Accepting it in a wildcard would let `..%2F..%2Fsecret` look like a path that a file action then
  trusts (security).
- **Unreadable path.** A malformed percent sequence or `%00` gives status 400, not 404. NUL truncates strings in C code
  and in file systems (security).
- **`url_for` values.** It refuses an empty value, a NUL byte and a value that forms the dot segment `.` or `..`, which
  matching would never read back and which clients resolve away (security). RFC 6570 expansion accepts them.
- **Invalid UTF-8.** A decoded value is bytes, not checked: RFC 3986 percent-encodes octets and requires no encoding.
  Validation belongs to the schemas.
- **Trailing slash.** `/a` and `/a/` are the same path by default, though RFC 3986 treats them as two URIs. It is the
  behaviour users expect of a router, and `strict` is one option away.
- **Redirect.** The router never redirects, for example from `/a/` to `/a`: one path, one answer, with no second request.
  A redirect policy belongs to the application.

## Going further

- [Serve HTTP](serve-http.md): the next question. The routes are chosen; how does a server start, answer and stop?
- [Filters](filters.md): wrap routes with authentication and CORS, which the nested and prefixed modules above are ready
  for.
- [Build an application with feature modules](../make-it-serious/build-an-application.md): controllers, and how the
  kernel groups route modules.
- [Serve and export the contract](../make-it-serious/serve-and-export-the-contract.md): the route table becomes the
  OpenAPI document.
- [The HTTP model](../down-to-the-network/http-model.md): what a request and a response are on the wire.
- Reference: [`hecate.router`](../../reference/router/index.md).
