---
description: Accept what a browser form sends and what a file upload sends - read urlencoded forms and multipart messages in an action, store the cover image of a book under a name you chose, never trust a filename or a media type the client claims, and know every limit and refusal.
order: 5
---

# Handle forms and multipart

*A client wants to send me something that is not JSON: an HTML form, or the cover image of a book. How do I read it, and what must I never believe?*

The bookshelf speaks JSON. But a plain HTML page posts a form, and a book needs a cover image, which no one wants to send as
JSON text. Both arrive as the content of a request in two other formats. This page shows them, builds the cover upload
of the bookshelf, and puts the stress where it belongs: **everything a client sends about a file is a claim**, and your
code must not take a claim for a fact. The code is the project `examples/bookshelf-traffic`.

The form parsers are pure Lua. They need no native module.

## Two formats

A request tells its format in its `Content-Type` field. There are three that matter to the bookshelf.

- `application/json`, the one you know.
- `application/x-www-form-urlencoded`: what a browser sends for a `<form>` by default. The content is a list of
  `name=value` pairs joined by `&`, with special characters written as `%XX` and a space as `+`:
  `name=Ursula+K.+Le+Guin`. A name may repeat (`tag=math&tag=code`).
- `multipart/form-data`: what a browser sends when a form holds a file. The content is a sequence of **parts**, each with
  its own header fields and its own content, separated by a **boundary**, a line made of a random string that the sender
  chose and announced in the `Content-Type`:

```text
Content-Type: multipart/form-data; boundary=XYZ

--XYZ
Content-Disposition: form-data; name="alt"

A grey cover with a lantern
--XYZ
Content-Disposition: form-data; name="cover"; filename="dispossessed.png"
Content-Type: image/png

<the bytes of the image>
--XYZ--
```

Each part has a `name` (the form field), and a file part also has a `filename` and a `content_type`. The last boundary
ends with two more dashes.

```mermaid
flowchart TD
    R["request<br/>Content-Type says the format"] --> J["application/json<br/>the kernel reads it"]
    R --> U["urlencoded<br/>request:read_form()"]
    R --> M["multipart<br/>request:stream_parts()"]
```

The kernel reads only JSON for you, and only when the route declares `content`. For the other two, a route declares no
`content`, and the action asks for the content itself, as below.

## Read a urlencoded form

`request:read_form(limits?)` reads the content and returns a `Form`. A `Form` has `get(name)`, the first value or
`nil`, `get_all(name)`, every value in order, and `count()` and `pairs()`.

<!-- example: packages/http/examples/hecate.http.Request.read_form.lua -->
```lua
-- An action that reads a urlencoded form. The client sends pairs with
-- `form`; a name that repeats keeps its order.
local reactor = require("hecate.reactor")
local http = require("hecate.http")

local function action(request)
  local form = request:read_form({ max_pairs = 50 })
  local tags = table.concat(form:get_all("tag"), ",")
  return http.Response(200, { content = form:get("name") .. " " .. tags })
end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local url = "http://127.0.0.1:" .. listener:local_address().port .. "/"
  local client <close> = http.Client()
  local response = client:post(url, nil, {
    form = { { "name", "Ada Lovelace" }, { "tag", "math" }, { "tag", "code" } },
  })
  print(response:read_content())
  -- Prints: Ada Lovelace math,code
  server:shutdown()
  reactor.join(serving)
end)
```

The bookshelf uses it for `POST /authors/form`, an author added from a plain HTML page: the action reads the form,
checks the `name` with the same schema as the JSON route, and answers like it. The first half of the script below calls
it.

`read_form` raises a `FormError` with status 415 when the `Content-Type` is not urlencoded. The parser is strict by
choice. These inputs are refused with a 400 instead of being guessed at: a malformed percent sequence (`%`, `%4`, `%zz`),
text that is not valid UTF-8, and a NUL byte. `+` is a space, `%XX` is a byte, the first `=` splits a name from its
value, and empty pairs between `&` are skipped. The limits are `max_pairs` (1000) and `max_size` (1 MiB); over either,
the form is refused with a 413. The `max_content` of the server applies first, and `limits.max_size` can only lower it.

To build the text yourself, use `http.form.encode_urlencoded(pairs)`. To parse a string without a request, use
`http.form.parse_urlencoded(text, limits?)`.

## Upload a cover: read a multipart message

`request:stream_parts(limits?)` returns a reader. `reader:next_part()` suspends until the next part is ready and returns a
`Part`, or `nil` after the last one. A part has `name`, `filename` and `content_type`, its own `fields`,
`read_content(limit?)`, `stream_content()` and `safe_filename()`.

The reader pulls content only when it needs it. It holds one chunk, the header fields of the current part and the tail of
a possible boundary: never the whole message. A part you leave unread is skipped. Parts arrive in order, and duplicate
names are delivered in order too.

This is the route module that takes the cover of a book.

<!-- example: examples/bookshelf-traffic/src/bookshelf/covers.lua -->
```lua
-- The route module of the covers, under the prefix `/books`: the cover image
-- of a book, uploaded as multipart/form-data and downloaded back.
local hecate = require("hecate")
local http = require("hecate.http")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")

local covers = {}

-- The largest cover, in bytes.
covers.MAX_COVER = 512 * 1024

-- The first bytes of the two image formats the shelf accepts. The client's
-- `Content-Type` and file name are claims; the bytes are the evidence.
local SIGNATURES = {
  { prefix = "\137PNG\r\n\26\n", media_type = "image/png", extension = "png" },
  { prefix = "\255\216\255", media_type = "image/jpeg", extension = "jpg" },
}

--- What the bytes are, by their signature: the media type and the extension
--- to use, or nil.
---@param bytes string
---@return { media_type: string, extension: string }?
function covers.sniff(bytes)
  for _, signature in ipairs(SIGNATURES) do
    if bytes:sub(1, #signature.prefix) == signature.prefix then return signature end
  end
  return nil
end

--- Reads the multipart upload of a cover: a part `cover` with the image and
--- an optional part `alt` with its description.
---@async
---@param request hecate.kernel.Request
---@return string? bytes
---@return string? original_name  the name the client sent, never used as a path
---@return string? alt
local function read_cover(request)
  local reader = request:stream_parts({ max_parts = 4, max_part_size = covers.MAX_COVER })
  local bytes, original_name, alt
  while true do
    local part = reader:next_part()
    if part == nil then break end
    if part.name == "cover" then
      -- `part.filename` is the client's text. Keep the conservative base name
      -- as data, never as a path.
      bytes, original_name = part:read_content(), part:safe_filename()
    elseif part.name == "alt" then
      alt = part:read_content(200)
    end
  end
  return bytes, original_name, alt
end

--- The route module of the covers over a catalogue.
---@param shelf traffic.Store
---@param protect hecate.kernel.Filter  the filter of the routes that write
---@return hecate.kernel.RouteModule
function covers.routes(shelf, protect)
  local routes = hecate.routes("covers", { prefix = "/books" })

  routes:put("/{id}/cover", {
    name = "books.cover.put",
    summary = "Uploads the cover image of a book (multipart/form-data)",
    parameters = { path = { id = schemas.BookId } },
    responses = {
      [201] = schemas.CoverReceipt,
      [404] = hecate.problem.NotFound,
      [415] = hecate.problem.UnsupportedMediaType,
      [422] = hecate.problem.UnprocessableContent,
    },
    filters = { protect },
    action = function(request)
      local id = assert(request.parameters.path).id
      if not shelf.books[id] then return catalogue.find_book(shelf, id) end
      local bytes, original_name, alt = read_cover(request)
      if bytes == nil then
        return hecate.problem.UnprocessableContent({ detail = "The part `cover` is missing." })
      end
      local kind = covers.sniff(bytes)
      if kind == nil then
        return hecate.problem.UnsupportedMediaType({ detail = "The cover must be a PNG or a JPEG image." })
      end
      -- The file name is ours. The name the client sent is only data.
      local cover = {
        book_id = id,
        file = ("cover-%d.%s"):format(id, kind.extension),
        original_name = original_name,
        media_type = kind.media_type,
        size = #bytes,
        alt = alt,
        bytes = bytes,
      }
      catalogue.set_cover(shelf, cover)
      return hecate.respond(201, cover)
    end,
  })

  routes:get("/{id}/cover", {
    name = "books.cover.get",
    summary = "Downloads the cover image of a book",
    parameters = { path = { id = schemas.BookId } },
    responses = { [200] = true, [404] = hecate.problem.NotFound },
    action = function(request)
      local cover = shelf.covers[assert(request.parameters.path).id]
      if cover == nil then
        return hecate.problem.NotFound({ detail = "This book has no cover." })
      end
      return http.Response(200, {
        fields = http.Fields({ ["Content-Type"] = cover.media_type }),
        content = cover.bytes,
      })
    end,
  })

  return routes
end

return covers
```

Read the action of `PUT /books/{id}/cover`, because every line is a decision.

1. The book must exist. The action checks it first, and answers `404` before it reads any content.
2. `read_cover` walks the parts. The part `cover` is read with a bound (`max_part_size`, here 512 KiB), the part `alt` with
   a bound of 200 bytes. No read is unbounded.
3. The bytes are examined. `sniff` compares the first bytes with the signature of a PNG and of a JPEG, and decides the
   media type from *them*.
4. The file name is chosen by the application: `cover-<id>.<extension>`. What the client called the file is kept as
   data, in `original_name`.

The script `tour/forms.lua` sends requests to these routes. Run it with `hecate run tour/forms.lua`.

<!-- example: examples/bookshelf-traffic/tour/forms.lua -->
```lua
-- Forms and uploads: an author from an HTML form, and the cover of a book
-- from a multipart upload. Run it from the project directory:
-- `hecate run tour/forms.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

local PNG = "\137PNG\r\n\26\n" .. ("\0"):rep(32)

reactor.run(function()
  local client = test.boot(bookshelf.options())
  local bearer = { Authorization = "Bearer s3cret" }

  -- An HTML form arrives as `name=value` pairs joined by `&`.
  local body = http.form.encode_urlencoded({ { "name", "Ursula K. Le Guin" } })
  print(body)
  -- Prints: name=Ursula+K.+Le+Guin
  local form_fields = {
    Authorization = bearer.Authorization,
    ["Content-Type"] = "application/x-www-form-urlencoded",
  }
  local author = client:post("/authors/form", { content = body, fields = form_fields })
  print(author.status, pretty(author:read_json()))
  -- Prints: 201	{
  --   "id": 1,
  --   "name": "Ursula K. Le Guin"
  -- }

  -- The parser is strict: a broken percent sequence is a 400, and JSON sent
  -- to a form route is a 415. Neither answer echoes what was sent.
  local broken = client:post("/authors/form", { content = "name=%zz", fields = form_fields })
  print(broken.status, broken:read_json().title)
  -- Prints: 400	Bad Request
  local wrong = client:post("/authors/form", { json = { name = "X" }, fields = bearer })
  print(wrong.status, wrong:read_json().title)
  -- Prints: 415	Unsupported Media Type

  -- A book to attach a cover to.
  client:post("/books", {
    json = { title = "The Dispossessed", isbn = "9780061054884", author_id = 1 },
    fields = bearer,
  })

  -- A multipart message: a file part with a hostile file name, and a text
  -- part. `build` returns the content and the `Content-Type` with the boundary.
  local function upload(id, parts)
    local content, content_type = http.multipart.build(parts)
    ---@cast content string
    return client:put("/books/" .. id .. "/cover", {
      content = content,
      fields = { Authorization = bearer.Authorization, ["Content-Type"] = content_type },
    })
  end
  local stored = upload(1, {
    { name = "alt", content = "A grey cover with a lantern" },
    { name = "cover", filename = "../../etc/passwd.png", content_type = "image/png", content = PNG },
  })
  print(stored.status, pretty(stored:read_json()))
  -- Prints: 201	{
  --   "alt": "A grey cover with a lantern",
  --   "book_id": 1,
  --   "file": "cover-1.png",
  --   "media_type": "image/png",
  --   "original_name": "passwd.png",
  --   "size": 40
  -- }

  local fetched = client:get("/books/1/cover")
  print(fetched.status, fetched.fields:get("Content-Type"), #fetched:read_content())
  -- Prints: 200	image/png	40

  -- The client's claims are not the evidence: a text file called `cover.png`
  -- with the media type `image/png` is refused after its bytes are read.
  local fake = upload(1, {
    { name = "cover", filename = "cover.png", content_type = "image/png", content = "<?php echo 1;" },
  })
  print(fake.status, fake:read_json().detail)
  -- Prints: 415	The cover must be a PNG or a JPEG image.

  local empty = upload(1, { { name = "alt", content = "no image" } })
  print(empty.status, empty:read_json().detail)
  -- Prints: 422	The part `cover` is missing.

  -- A part over its limit is a 413, and the file is never kept.
  local large = upload(1, {
    { name = "cover", filename = "big.png", content = PNG .. ("x"):rep(600 * 1024) },
  })
  print(large.status, large:read_json().title)
  -- Prints: 413	Content Too Large
end)
```

Walk through the prints.

The first two are the urlencoded form: the pairs on the wire, then the author created from them. Notice what the errors
do. A broken percent sequence is a `400`, and JSON sent to a form route is a `415`. Neither answer repeats what the client
sent.

Then the cover. The file part was sent with the name `../../etc/passwd.png`, a classic attempt to write outside the
upload directory. The receipt says what the application kept: `file` is `cover-1.png`, a name it generated, and
`original_name` is `passwd.png`, the conservative base name of what was sent. The directories are gone. The `size` is 40
bytes, the bytes that were read. The download that follows serves the image with the media type the *application*
decided.

The next two prints are refusals. A text called `cover.png`, with the media type `image/png` in its part, is refused with
`415`: the claims said image, the bytes did not. An upload without a `cover` part is a `422`. And a cover of 600 KiB is a
`413`: it crossed `max_part_size`, and the content was never kept.

## Never trust what a client says about a file

> [!WARNING] A client filename is not a path, and a media type is not a fact
> `part.filename` and `part.content_type` are the raw values the client sent. Store the file under a name you generate,
> and keep the client's name as data. Decide the type from the bytes. No code of `hecate.http` opens a file by a client
> name.

`part:safe_filename()` reduces the filename to a conservative base name, which is why the receipt shows `passwd.png`:

- it removes the directories (`/` and `\`), the control characters and the characters `< > : " | ? *`;
- it removes leading dots, and trailing dots and spaces;
- it cuts the name to 255 bytes, never inside a UTF-8 character;
- it returns `nil` for a Windows device name (`CON`, `PRN`, `AUX`, `NUL`, `COM1` to `COM9`, `LPT1` to `LPT9`, with or
  without an extension), and when nothing is left.

The result is still the client's choice. It reduces the risk of a path trick; it does not make the name trustworthy.
That is why the application does not use it as a path either.

## Limits and refusals

The limits of a multipart message, and what happens beyond them:

- `max_parts`: 100 parts. Over it, a 413.
- `max_part_fields_size`: 8192 bytes for the header fields of one part. Over it, a 413.
- `max_part_size`: 1 MiB for one part. Over it, a 413 (`ContentError`).
- `max_total_size`: 1 MiB for the whole message. Over it, a 413.

The `max_content` of the server bounds the whole message first. Raise both when you accept larger uploads, and lower them
(as `covers.lua` does) when you accept less.

The reader does not parse a nested `multipart/mixed`: it arrives as one part, with the inner message as its content.
`Content-Transfer-Encoding` is ignored.

A `FormError` carries `context.reason` and `context.status`. In an action you can let it escape: the server answers with
[problem details](../../reference/glossary.md#http) that echo nothing of the input.

- `unsupported_media_type`: 415.
- `bad_boundary`, `bad_part_fields`, `missing_name`, `truncated`: 400.
- `too_many_parts`, `part_fields_too_large`, `total_too_large`: 413.
- `bad_percent_encoding`, `invalid_utf8`, `nul_in_value`: 400.
- `too_many_pairs`, `too_large`: 413.

## Send forms and multipart with the client

The same formats are available when your code is the client (see [Use the HTTP client](use-the-http-client.md)). Pass
`form` to send urlencoded content, a list of `{ name, value }` pairs:

```lua
client:post(url, nil, { form = { { "q", "lua 5.5" }, { "page", "2" } } })
```

Pass `multipart` to send `multipart/form-data`. Each part is `{ name, filename?, content_type?, content }`, and `content` is
a string or a function that streams:

```lua
client:post(url, nil, {
  multipart = {
    { name = "title", content = "report" },
    { name = "upload", filename = "data.csv", content_type = "text/csv",
      content = function(write) write("a,b\n"); write("1,2\n") end },
  },
})
```

The boundary is random. With only string parts the message is sent with `Content-Length` and can be replayed. With a
function part it is streamed with the chunked coding. The script above uses `http.multipart.build(parts)`, which returns
the content and the `Content-Type` with its boundary, to talk to the application without a socket.

## Going further

- [Stream HTTP content](stream-http-content.md): the next question. A cover is small; a whole catalogue is not. Read and
  write content piece by piece.
- [Use the HTTP client](use-the-http-client.md): send forms and files to another service.
- [Serve HTTP](serve-http.md): where `max_content` and the other limits of the server are set.
- [Set limits, timeouts and TLS](../ship-it/http-limits-timeouts-and-tls.md): the limits a public server needs.
- [Encode and decode JSON](encode-and-decode-json.md): the format the rest of the API uses.
- [The HTTP model](../down-to-the-network/http-model.md): messages, fields and content on the wire.
