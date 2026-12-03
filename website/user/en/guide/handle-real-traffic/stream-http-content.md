---
description: Export the whole catalogue as a streamed response and import a big file as a stream read line by line, without holding either in memory - what a stream and back-pressure are, how the server frames and bounds content, what happens to content an action does not read, and the limits of today.
order: 6
---

# Stream HTTP content

*The catalogue has grown to a hundred thousand books. How do I send it all, and read a file that size, without holding it in memory?*

A list of ten books fits in a string. A hundred thousand books, as JSON, are tens of megabytes. If the action builds that
text, it holds it in memory while it is written, and ten clients asking at once hold ten copies. A **stream** avoids it:
the content is produced, sent and forgotten piece by piece, so memory use stays constant however large the content is.
This page builds two routes of the bookshelf that way, an export and an import. The code is the project
`examples/bookshelf-traffic`.

## What a stream is

A [stream](../../reference/glossary.md#concurrency) is an ordered sequence of bytes that is read, written and closed in
order. You do not get the whole at once. You get **chunks**, as they arrive, and when there are no more, the stream says
so.

On the wire, HTTP/1.1 can send a response whose length is not known in advance. Instead of a `Content-Length`, the server
declares `Transfer-Encoding: chunked`, and sends each piece with its own size, then a last empty piece. The client reads
chunks until the end. Nothing in your code writes sizes: you write bytes, and the server frames them.

Streaming relies on [back-pressure](../../reference/glossary.md#concurrency): a producer suspends while its consumer is
slower, instead of buffering without bound.

```mermaid
flowchart TD
    P["producer<br/>reads the books"] -->|"write(chunk)"| B["kernel buffers<br/>and the network"]
    B -->|"slow client:<br/>write waits"| P
    B --> C["client<br/>reads chunk by chunk"]
```

On the server it works in both directions. A client that reads more slowly than your action writes makes the `write` call
*suspend*: the coroutine waits, the reactor serves other requests, and nothing piles up in memory. A client that sends
faster than your action reads waits in the kernel buffers in the same way.

## Stream a response: export the catalogue

To stream a response, give `content` a function. It receives `write` and `flush`: each `write(data)` sends a chunk, and
`flush()` pushes what was written to the client at once. The function runs inside the
[scope](../../reference/glossary.md#concurrency) of the request.

This is the route module of the transfers. Look at `export` first: one JSON object per line, written as the books are
read. The format is called NDJSON (newline-delimited JSON): a file of independent JSON values, one per line. It is
streamable because each line stands alone, unlike one big array that is not valid until its last bracket.

<!-- example: examples/bookshelf-traffic/src/bookshelf/transfer.lua -->
```lua
-- The route module of the transfers, under the prefix `/books`: the whole
-- catalogue streamed out as JSON lines, and streamed in.
local hecate = require("hecate")
local http = require("hecate.http")
local json = require("hecate.json")
local catalogue = require("bookshelf.catalogue")
local lines = require("bookshelf.lines")
local schemas = require("bookshelf.schemas")

local transfer = {}

-- The longest line an import accepts, in bytes.
transfer.MAX_LINE = 4096

--- The streamed export: one JSON object per line (NDJSON), written as the
--- books are read, so the response is never built in memory.
---@param shelf traffic.Store
---@return hecate.http.Response
local function export(shelf)
  return http.Response(200, {
    fields = http.Fields({ ["Content-Type"] = "application/x-ndjson" }),
    content = function(write)
      for _, book in ipairs(shelf.books) do
        write(json.encode(schemas.Book:represent(book), { canonical = true }) .. "\n")
      end
    end,
  })
end

--- Reads an import: one JSON object per line, each validated like a book
--- added with `POST /books`. A bad line is reported with its number and does
--- not stop the others.
---@async
---@param shelf traffic.Store
---@param request hecate.kernel.Request
---@return { imported: integer, rejected: { line: integer, reason: string }[] }
local function import(shelf, request)
  local report = { imported = 0, rejected = {} }
  local function reject(number, reason)
    report.rejected[#report.rejected + 1] = { line = number, reason = reason }
  end
  for number, line in lines.each(request:stream_content(), transfer.MAX_LINE) do
    local decoded, value = pcall(json.decode, line)
    if line == "" then
      -- A blank line is skipped.
    elseif not decoded then
      reject(number, "not JSON: " .. tostring(value.context.reason) .. " at column " .. value.context.column)
    else
      local ok, built = schemas.NewBook:build(value)
      if not ok then
        local first = assert(built)[1]
        reject(number, first.path .. " " .. first.code)
      else
        local added, failure = pcall(catalogue.add_book, shelf, built)
        if added then
          report.imported = report.imported + 1
        else
          reject(number, tostring(failure.title))
        end
      end
    end
  end
  return report
end

--- The route module of the transfers over a catalogue.
---@param shelf traffic.Store
---@param protect hecate.kernel.Filter  the filter of the routes that write
---@return hecate.kernel.RouteModule
function transfer.routes(shelf, protect)
  local routes = hecate.routes("transfer", { prefix = "/books" })

  -- `/books/export` is a literal segment: it wins over `/books/{id}`.
  routes:get("/export", {
    name = "books.export",
    summary = "Streams the whole catalogue, one JSON object per line",
    responses = { [200] = true },
    action = function() return export(shelf) end,
  })

  routes:post("/import", {
    name = "books.import",
    summary = "Imports books from a stream of JSON lines",
    responses = {
      [200] = schemas.ImportReport,
      [413] = hecate.problem.ContentTooLarge,
    },
    filters = { protect },
    action = function(request) return import(shelf, request) end,
  })

  return routes
end

return transfer
```

The route returns an `http.Response` directly. The kernel serialises a value, but a response that you build yourself, with
a `Content-Type` and a function as content, is passed through. The route declares `[200] = true`: a status without a
declared schema.

## Read a request as a stream: import a file

The other direction. The server reads the content of a request only when the action asks for it. There are two ways.

`request:read_content(limit?)` returns the whole content as a string, bounded by the `max_content` option of the server
(1 MiB by default) and by `limit` when that is lower. Content over the bound raises a `ContentError` with status 413. When
the request declares a `Content-Length` over `max_content`, the action does not even run.

`request:stream_content()` returns a `ContentStream`, which you read chunk by chunk. `read()` returns the next chunk, and
`nil` after the last. It also has `read_all(limit?)` and `is_finished()`. The stream of a request is bounded by
`max_content` too.

A chunk is not a line. The network cuts the bytes where it likes, in the middle of a title, in the middle of a number. To
read an NDJSON file you must put the pieces back together, and you must not let a client abuse that. This is the helper
the import uses:

<!-- example: examples/bookshelf-traffic/src/bookshelf/lines.lua -->
```lua
-- Reads a stream of bytes line by line, holding one line in memory at a
-- time, however the chunks cut the text.
local hecate = require("hecate")

local lines = {}

--- Iterates over the lines of a stream: the line number and the line without
--- its line ending. A line longer than `max_line` bytes is refused with a 413
--- problem, so that a client cannot make the application buffer a whole file
--- by never sending a newline.
---@async
---@param stream hecate.http.ContentStream|{ read: fun(self: any): string? }
---@param max_line integer
---@return fun(): integer?, string?
function lines.each(stream, max_line)
  local pending, number, finished = "", 0, false
  local function refuse()
    error(hecate.problem.ContentTooLarge({
      detail = ("A line is longer than %d bytes."):format(max_line),
      extensions = { line = number + 1 },
    }))
  end
  return function()
    while true do
      local newline = pending:find("\n", 1, true)
      if newline then
        if newline - 1 > max_line then refuse() end
        local line = pending:sub(1, newline - 1)
        pending = pending:sub(newline + 1)
        number = number + 1
        return number, (line:gsub("\r$", ""))
      end
      if #pending > max_line then refuse() end
      if finished then
        if pending == "" then return nil end
        local line = pending
        pending, number = "", number + 1
        return number, line
      end
      local chunk = stream:read()
      if chunk == nil then finished = true else pending = pending .. chunk end
    end
  end
end

return lines
```

It keeps the text received so far, hands out each complete line, and keeps the rest for the next chunk. It holds one line,
never the file. And it has a bound: a line longer than `max_line` is refused with a `413` problem. Without it, a client
that never sends a newline would make the server buffer the stream whole, which was the thing we wanted to avoid.

Now the import action, in `transfer.lua` above. For each line it decodes the JSON, builds a `NewBook` with the schema (the
same rules as `POST /books`), and adds the book. A bad line does not stop the others. It is reported with its number, so
the person who prepared the file knows which line to fix.

The script `tour/streaming.lua` runs the two routes on a real socket, because streaming is about the network. Run it with
`hecate run tour/streaming.lua`.

<!-- example: examples/bookshelf-traffic/tour/streaming.lua -->
```lua
-- Streams on a real socket: the catalogue exported line by line, and a big
-- import read as it arrives. Run it from the project directory:
-- `hecate run tour/streaming.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local lines = require("bookshelf.lines")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

reactor.run(function()
  local application = bookshelf.application({ signals = false })
  local server = http.Server(application:boot(), { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local base = "http://127.0.0.1:" .. listener:local_address().port
  local client <close> = http.Client()
  local bearer = { Authorization = "Bearer s3cret" }

  client:post(base .. "/authors", { name = "Frank Herbert" }, { fields = bearer }):read_content()
  client:post(base .. "/authors", { name = "Jane Austen" }, { fields = bearer }):read_content()

  -- The import: the client sends the file in pieces that cut the lines
  -- anywhere. The server holds one line at a time, never the whole file.
  local pieces = {
    '{"title":"Dune","isbn":"9780441172719","author_id":1,"year":1965}\n{"title":"Em',
    'ma","isbn":"9780141439587","author_id":2}\n{"title":\n\n{"title":"Dune",',
    '"isbn":"9780441172719","author_id":1}\n{"title":"Persuasion","isbn":"9780141439682",',
    '"author_id":2}',
  }
  local imported = client:post(base .. "/books/import", function(write)
    for _, piece in ipairs(pieces) do write(piece) end
  end, { fields = bearer })
  print(imported.status, pretty(imported:read_json()))
  -- Prints: 200	{
  --   "imported": 3,
  --   "rejected": [
  --     {
  --       "line": 3,
  --       "reason": "not JSON: syntax at column 10"
  --     },
  --     {
  --       "line": 5,
  --       "reason": "Duplicate ISBN"
  --     }
  --   ]
  -- }

  -- The export: the response has no length, it is sent as the books are
  -- read. The client reads it as a stream too, one line at a time.
  local response <close> = client:get(base .. "/books/export")
  print(response.status, response.fields:get("Content-Type"), response.fields:get("Transfer-Encoding"))
  -- Prints: 200	application/x-ndjson	chunked
  for number, line in lines.each(response:stream_content(), 4096) do
    local book = json.decode(line)
    print(number, book.id, book.title)
    -- Prints: 1	1	Dune
    -- 2	2	Emma
    -- 3	3	Persuasion
  end

  -- A client that never sends a newline cannot make the server buffer for
  -- ever: a line over the limit is a 413.
  local endless = client:post(base .. "/books/import", function(write)
    for _ = 1, 3 do write(("x"):rep(2048)) end
  end, { fields = bearer })
  print(endless.status, endless:read_json().detail)
  -- Prints: 413	A line is longer than 4096 bytes.

  server:shutdown(5)
  reactor.join(serving)
  application.container:close()
end)
```

First the import. The client sends the file in four pieces that cut the lines anywhere, even inside `"Em`/`ma"`. The
answer says three books were imported, and rejected line 3, a title that is not finished, and line 5, a book whose ISBN is
already on the shelf. Line 4 is blank and is skipped, though it counts in the numbering. Notice that the reported numbers
are those of the *file*, whatever the chunks were.

Then the export. The response has no length: `Transfer-Encoding` is `chunked`, and the `Content-Type` says
`application/x-ndjson`. The client reads it as a stream too, with the same helper, one line at a time, and prints the
three books. It never holds the whole answer.

Last, the endless line. Three pieces of 2048 bytes without a newline pass the limit of 4096 bytes, and the answer is a
`413` problem that says so.

## How the server frames content

The framing of a response depends on what you declared:

- **No `Content-Length`**: the server sends the content with the chunked transfer coding.
- **A `Content-Length` field**: the server sends the raw bytes, and you must write exactly that many. When you write
  another number, the server cuts the content and closes the connection.
- **Nothing, to an HTTP/1.0 client**: the server sends the content, which ends when the connection closes.

### A slow reader

The `write` call suspends while the client is slow. `write_timeout` (60 seconds) bounds one write: it closes the
connection of a reader that never reads, and the writing action then gets a `DeadlineExceededError`.

> [!WARNING] A disconnected client is not detected yet
> While your action runs, nothing reads the connection. A client that left is noticed only at the next write, which
> fails. A long computation keeps running until then (OQ-70).

### What happens to content the action does not read

What the action leaves unread is drained after the response, so that the next request on the connection can be parsed.
The drain reads up to `max_content`, within `drain_timeout` (5 seconds).

A client may send `Expect: 100-continue` and wait before it sends the content: it asks "will you accept this?" before
sending a big upload. The server answers `100 Continue` when the action first reads. If the action answers without reading
(a `401` from a filter, for example), the content was never asked for: the server then closes the connection after its
answer, and the client must open a new one. This is one more reason for the authentication filter of
[Filters](filters.md) to run before any read.

## Going further

- [Use the HTTP client](use-the-http-client.md): the next question. Read a response as a stream from another service, and
  what the client does with its connections.
- [Handle forms and multipart](handle-forms-and-multipart.md): a small, bounded read of content; the cover upload.
- [Set limits, timeouts and TLS](../ship-it/http-limits-timeouts-and-tls.md): `max_content`, `write_timeout`,
  `drain_timeout` and the other limits.
- [Serve HTTP](serve-http.md): the server that frames the content.
- [Deadlines and cancellation](../concurrency-and-processes/deadlines-and-cancellation.md): bound a long stream.
- [The HTTP model](../down-to-the-network/http-model.md): framing, chunked coding and connections in detail.
