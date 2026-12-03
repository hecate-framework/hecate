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
