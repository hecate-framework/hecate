--- A line protocol for a bookshelf worker: one line asks, one line answers.
---
--- `FIND <isbn>` is answered by `OK <title>` or `NONE`; anything else is
--- answered by `ERR <reason>`. Lines end with a line feed.
local reactor = require("hecate.reactor")
local core = require("hecate.core")
local net = require("hecate.net")

local shelfnet = {}

--- The longest request line a worker reads, in bytes.
shelfnet.MAX_LINE = 64

--- The titles of a shelf, by ISBN.
---@alias shelfnet.Catalogue table<string, string>

--- A connection of any transport: TCP, a Unix socket or TLS.
---@alias shelfnet.Connection
---| hecate.net.TcpStream
---| hecate.net.PipeStream
---| hecate.net.TlsStream

--- The answer to one request line.
---@param catalogue shelfnet.Catalogue
---@param line string
---@return string
function shelfnet.answer(catalogue, line)
  local isbn = line:match("^FIND (%d+)$")
  if isbn == nil then return "ERR expected FIND <isbn>" end
  local title = catalogue[isbn]
  if title == nil then return "NONE" end
  return "OK " .. title
end

--- Serves one connection until the client closes its end.
---@param connection shelfnet.Connection
---@param catalogue shelfnet.Catalogue
function shelfnet.serve_connection(connection, catalogue)
  local peer <close> = connection
  local reader = peer:reader({ limit = shelfnet.MAX_LINE })
  local writer = peer:writer()
  while true do
    local ok, line = pcall(reader.read_line, reader)
    if not ok then
      -- A line over the limit: answer, then drop the client.
      if not core.is_instance_of(line, core.ProtocolError) then error(line, 0) end
      writer:write("ERR line too long\n")
      writer:flush()
      return
    end
    if line == nil then return end -- the client closed its end
    writer:write(shelfnet.answer(catalogue, line) .. "\n")
    writer:flush()
  end
end

--- Accepts connections for ever and serves each in a computation of its own,
--- so a slow client never delays the others. Cancel its future to stop it.
---@param listener hecate.net.TcpListener
---@param catalogue shelfnet.Catalogue
function shelfnet.serve(listener, catalogue)
  while true do
    reactor.fork(shelfnet.serve_connection, listener:accept(), catalogue)
  end
end

--- Asks for one ISBN on a connection and returns the answer line.
---@param reader hecate.net.BufferedReader
---@param writer hecate.net.BufferedWriter
---@param isbn string
---@return string
function shelfnet.find(reader, writer, isbn)
  writer:write("FIND " .. isbn .. "\n")
  writer:flush()
  return (assert(reader:read_line(), "the worker closed the connection"))
end

return shelfnet
