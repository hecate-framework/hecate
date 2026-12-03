--- Helpers to talk HTTP as bytes, the way a client that is not an HTTP
--- library would: write bytes to a socket, read what comes back.
local net = require("hecate.net")

local wire = {}

--- Writes `bytes` to the server on `port` and returns everything that comes
--- back until the server closes the connection.
---@param port integer
---@param bytes string
---@return string
function wire.converse(port, bytes)
  local connection <close> = net.connect("127.0.0.1", port)
  connection:write(bytes)
  local received = {}
  while true do
    local chunk = connection:read()
    if chunk == nil then break end
    received[#received + 1] = chunk
  end
  return table.concat(received)
end

--- Makes the line ends of a message visible, and drops its `Date` field,
--- which changes at every run.
---@param message string
---@return string
function wire.visible(message)
  local text = message:gsub("Date: [^\r]*\r\n", "")
  return (text:gsub("\r\n", "\\r\\n\n"))
end

--- The status line of a response, without its line end.
---@param message string
---@return string?
function wire.status(message)
  return message:match("^HTTP/1.1 ([^\r]*)\r\n")
end

return wire
