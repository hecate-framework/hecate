---
description: See where data silently changes between a JSON text and a Lua value - big integers, whole floats, null, empty lists - and how hecate.json keeps each one intact, how to write stable text, and how to read the position of a decode error and bound a hostile input.
order: 4
---

# Encode and decode JSON

*My API reads and writes JSON all day. Where can the data silently change on the way, and what does hecate do about it?*

Every request body and every response of the bookshelf is JSON text
([RFC 8259](https://www.rfc-editor.org/rfc/rfc8259)). The framework reads and writes it for you, so you rarely call
`hecate.json` yourself. But a few facts about it explain behaviour you will otherwise meet as a surprise: why an ID does
not lose its last digits, why a book without tags answers `[]` and not `{}`, why an import file is refused at "line 3,
column 20". This page explains them with the data of the bookshelf. The code is the project
`examples/bookshelf-traffic`.

`hecate.json` has no pure-Lua fallback: it needs its native module. In a clone of the repository, build it once with
`lua tools/run.lua build-native json`.

## Two worlds that do not match

JSON and Lua look alike, and they are not the same. A text goes in, a Lua value comes out, and a text goes out again.
Four differences can change the data on that trip.

```mermaid
flowchart TD
    T["JSON text"] --> D["decode"]
    D --> L["Lua value"]
    L --> E["encode"]
    E --> O["JSON text"]
```

- **Numbers.** JSON has one kind of number. Lua 5.5 has integers and floats. A JavaScript client, and many JSON
  libraries, turn every number into a 64-bit float, which cannot tell `9007199254740992` from `9007199254740993`.
- **`null`.** JSON has a `null`. Lua has `nil`, which in a table means *the key is absent*. An absent subtitle and a
  subtitle that is `null` are two different statements, and a PATCH needs to tell them apart.
- **Empty lists.** `[]` and `{}` are both an empty table in Lua. Nothing in the table says which one it was.
- **Order.** The members of a JSON object have no order. A Lua table has none either, so the text you write has no
  defined order unless you ask for one.

`hecate.json` keeps each of these differences visible instead of guessing. The script `tour/json.lua` shows how, on a
book that another system sends to the bookshelf. Run it with `hecate run tour/json.lua`.

## Decode a text

`json.decode(text, options?)` turns a JSON text into a Lua value.

<!-- example: examples/bookshelf-traffic/tour/json.lua -->
```lua
-- What `hecate.json` keeps and what it refuses, on the data of the
-- bookshelf. Run it from the project directory: `hecate run tour/json.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

-- A book as another system sends it: a big identifier, a price with a
-- fraction, a rating that happens to be whole, a missing subtitle and no tags.
local text = [[{"id":9007199254740993,"title":"Dune","price":12.5,]]
  .. [["rating":4.0,"subtitle":null,"tags":[]}]]
local book = json.decode(text)

-- Integers and floats stay apart. The identifier is above 2^53, where a
-- double cannot tell two neighbouring integers apart: it stays an integer.
print(math.type(book.id), math.type(book.price), math.type(book.rating))
-- Prints: integer	float	float
print(("%d"):format(book.id), ("%.0f"):format(book.id + 0.0))
-- Prints: 9007199254740993	9007199254740992

-- The text goes back out as it came in: 4.0 is still a float.
print(json.encode(book, { pretty = true, canonical = true }))
-- Prints: {
--   "id": 9007199254740993,
--   "price": 12.5,
--   "rating": 4.0,
--   "subtitle": null,
--   "tags": [],
--   "title": "Dune"
-- }

-- `null` is a value, not an absence: the key is there and holds `json.null`.
print(book.subtitle == json.null, book.subtitle == nil, rawget(book, "subtitle") ~= nil)
-- Prints: true	false	true

-- `[]` and `{}` are both an empty table in Lua. The decoder marks each one,
-- so that an empty list is written back as a list.
print(json.is_array(book.tags), json.encode(book.tags))
-- Prints: true	[]

-- A table you build has no mark. An empty one is written as an object.
print(json.encode({ title = "Dune", tags = {} }, { canonical = true }))
-- Prints: {"tags":{},"title":"Dune"}
print(json.encode({ title = "Dune", tags = json.array() }, { canonical = true }))
-- Prints: {"tags":[],"title":"Dune"}

-- The same book through the API: the schema represents it, `encode` writes it.
reactor.run(function()
  local client = test.boot(bookshelf.options())
  local bearer = { Authorization = "Bearer s3cret" }
  client:post("/authors", { json = { name = "Frank Herbert" }, fields = bearer })
  local added = client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1, year = 1965 },
    fields = bearer,
  })
  print(added.status, json.encode(added:read_json(), { pretty = true, canonical = true }))
  -- Prints: 201	{
  --   "author_id": 1,
  --   "id": 1,
  --   "isbn": "9780441172719",
  --   "title": "Dune",
  --   "year": 1965
  -- }
end)

-- A file to import, with a trailing comma on line 3. The error says what,
-- where in bytes, and where in lines and columns.
local file = '[\n  {"title": "Dune"},\n  {"title": "Emma",},\n  {"title": "Persuasion"}\n]'
local ok, err = pcall(json.decode, file)
print(ok, err.context.reason, err.context.offset, err.context.line, err.context.column)
-- Prints: false	syntax	42	3	20
local wrong = file:match("^[^\n]*\n[^\n]*\n([^\n]*)")
print(wrong)
-- Prints:   {"title": "Emma",},
print((" "):rep(err.context.column - 1) .. "^")
-- Prints:                    ^

-- Text that RFC 8259 allows but parsers disagree on is refused: two members
-- of one name, and a number no double can hold.
for _, doubtful in ipairs({ '{"isbn":"1","isbn":"2"}', '{"pages":1e999}' }) do
  local _, refused = pcall(json.decode, doubtful)
  print(doubtful, refused.context.reason)
  -- Prints: {"isbn":"1","isbn":"2"}	duplicate_member_name
  -- {"pages":1e999}	number_out_of_range
end

-- A request body is untrusted: bound its depth and its size.
local deep = ("["):rep(50) .. ("]"):rep(50)
local _, too_deep = pcall(json.decode, deep, { max_depth = 10 })
print(too_deep.context.reason)
-- Prints: depth_limit
local _, too_big = pcall(json.decode, file, { max_size = 20 })
print(too_big.context.reason)
-- Prints: size_limit
```

Read the prints in order.

**Integers stay integers.** The first print says `integer float float`: an integer literal becomes a Lua integer, and any
other number becomes a float. The second print is the reason this matters. The identifier of the book, 9007199254740993,
is above 2^53, where a float cannot tell two neighbouring integers apart. As an integer it is exact. Converted to a float
it becomes `9007199254740992`, another book. An API that treated identifiers as floats would answer with the wrong
record and never fail.

**Floats stay floats.** The rating `4.0` is written with a point, so it is a float, and the third print shows that
encoding writes it back as `4.0`, not `4`. A float is always written with a point or an exponent, and an integer never
is. So a round trip changes nothing. (A schema of type `integer` refuses `4.0`, because it is a float: see
[Validate input with schemas](../make-it-serious/validate-with-schemas.md).)

**`null` is a value.** The fourth print shows that the decoded subtitle is `json.null`, a value of its own, and that the
key is present in the table. `nil` would have meant "absent". The difference is real in an API: on a PATCH, an absent
subtitle means *leave it* and a `null` subtitle means *clear it*. The schema layer reads the difference for you
(`schema.sent`); here you see where it comes from.

**Empty lists keep their kind.** The decoder marks every array and every object it makes. `json.is_array(value)` and
`json.is_object(value)` read the mark, and `encode` uses it to write the same text back, so `tags` is written `[]` and
never `{}`.

**A table you build has no mark.** The two prints after it are the trap. A book you build with `tags = {}` encodes as
`"tags":{}`, an object. A client that does `book.tags.map(...)` breaks on it. Write `json.array()` for an empty list and
`json.object()` for an empty object. (When the kernel answers, the schema of the response knows `tags` is an array, and
`represent` marks it for you: this is a trap of hand-built values, not of responses.)

Then the same data through the API. The book added with `POST /books` comes back with its `id`, and the `year` is an
integer. Note that the response members are written in no defined order, so the script sorts them to print them.

## Write stable text

`json.encode(value, options?)` turns a Lua value into compact JSON text. The members of an object are written in no
defined order. Three options change the text.

- `pretty = true` writes one member or element per line, indented by two spaces. `indent` sets the indentation (a number
  of spaces, or a string of spaces and tabs) and implies `pretty`.
- `canonical = true` orders the members of every object by the UTF-16 code units of their names
  ([RFC 8785](https://www.rfc-editor.org/rfc/rfc8785)), so the same value always gives the same text.
- `canonical = "rfc8785"` writes the full JSON Canonicalization Scheme, for signing or hashing: compact text, every number
  an IEEE double in the ECMAScript format. An integer beyond 2^53 raises, because the scheme cannot write it exactly.

Why would the bookshelf want a stable text? To compute an `ETag` of a list of books, or to compare two exports, or to
write a test that compares texts: the same data must give the same bytes. The guide pages of this site print with
`canonical = true` for the same reason.

<!-- example: packages/json/examples/hecate.json.encode.lua -->
```lua
-- Encoding keeps the difference between integers and floats, writes `json.null`
-- explicitly, and orders members with `canonical` so that the text is stable.
local json = require("hecate.json")

print(json.encode({ b = 1, a = 2.0, c = json.null }, { canonical = true }))
-- Prints: {"a":2.0,"b":1,"c":null}
```

Notice `2.0` stays a float, `1` stays an integer, and `null` is written only because the table holds `json.null`:
a `nil` at the end of a table cannot be seen, so `encode` cannot write it.

## Read a decode error

A text that `decode` rejects raises a `DecodeError`. Its context says why, in `context.reason`, and where, as `offset`
(in bytes), `line` and `column`. Why does the position matter? Because the text is often a file that a person wrote, such
as the import of a catalogue, and "invalid JSON" is no help in a file of ten thousand lines.

The second half of the script decodes an import file with a trailing comma on line 3. The print gives the reason,
`syntax`, the byte offset 42, the line 3 and the column 20. The next two prints use them to show the line and put a
caret under the column: the caret sits under the `}` that follows the comma, where the parser gave up. An editor, or an
error message to the user, can do the same.

`decode` also rejects some texts that RFC 8259 permits, because parsers disagree on them and a disagreement is a
security hole (a value that one parser reads and another ignores):

- duplicate member names (`duplicate_member_name`);
- lone surrogates;
- a byte order mark;
- numbers outside the double range (`number_out_of_range`).

Three reasons carry no position: `duplicate_member_name` (the parser keeps none for it), `size_limit` (the whole text is
too long) and `out_of_memory` (a resource failure, not a defect of the text). The table of reasons and what to do about
each is in the
[package README](https://github.com/hecate-framework/hecate/blob/main/packages/json/README.md).

<!-- example: packages/json/examples/hecate.json.DecodeError.lua -->
```lua
-- A rejected text raises a `DecodeError` whose context names the reason and the
-- position.
local json = require("hecate.json")

local ok, err = pcall(json.decode, "[1, 2")
print(("%s %s %d %d"):format(ok, err.context.reason, err.context.line, err.context.column))
-- Prints: false syntax 1 6
```

## Bound what an untrusted text can cost

The body of a request comes from anyone. A text of a million nested brackets, or of a gigabyte, can exhaust the memory
or the stack of a server. Two options of `decode` bound it, and the last prints of the script show them.

- `max_depth` bounds the nesting of arrays and objects, from 1 to 1000 (the default). You can lower it, never raise it.
- `max_size` bounds the length of the text, in bytes (the default is 16 MiB). Raise it only for trusted text.

A text beyond a bound raises a `DecodeError` with the reason `depth_limit` or `size_limit`, before the work is done.

In an application you set the depth for every JSON the process reads and writes with the configuration key
`limits.max_depth` (see [Configure an application](../make-it-serious/configure-an-application.md)). The size of a
request body is bounded earlier still, by the `max_content` of the server (see [Serve HTTP](serve-http.md)). A request
body that is not valid JSON never reaches your action: the kernel answers `400`.

## Going further

- [Handle forms and multipart](handle-forms-and-multipart.md): the next question. Not everything a client sends is JSON:
  an HTML form, and a file.
- [Stream HTTP content](stream-http-content.md): when a JSON text is too big to hold, write and read it one line at a
  time.
- [Validate input with schemas](../make-it-serious/validate-with-schemas.md): `represent` and `build`, which sit between
  the JSON codec and your code, and `schema.sent` for PATCH.
- [Answer errors with problem details](../make-it-serious/map-domain-errors-to-problem-details.md): the answers are JSON
  too.
- Reference: [`hecate.json`](../../reference/json/index.md), [`DecodeError`](../../reference/json/DecodeError.md).
