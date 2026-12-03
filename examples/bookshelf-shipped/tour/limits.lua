-- What the limits of the server do. The application listens on a real
-- port here, with the limits of the configuration below. Run it from the
-- project directory: `hecate run tour/limits.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local http = require("hecate.http")
local json = require("hecate.json")
local net = require("hecate.net")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- The `http` section, set the way a deployment sets it: by variables of the
-- environment. Port 0 lets the system choose a free port, and one worker
-- keeps the application in this process.
local variables = {
  HECATE_SERVER__WORKERS = "1",
  HECATE_HTTP__PORT = "0",
  HECATE_HTTP__MAX_CONTENT = "120",
  HECATE_HTTP__HEAD_TIMEOUT = "1",
}
local configuration = config.load({
  properties = serving.properties,
  getenv = function(name) return variables[name] end,
  -- No file of `config/`: the script does not depend on where it runs.
  read_file = function() return nil, "no such file", true end,
})
print(configuration:get("http.max_content"), configuration:get("http.head_timeout"))
-- Prints: 120	1

reactor.run(function()
  local app = bookshelf.application({
    configuration = configuration,
    server = serving.server_options(configuration),
    signals = false,
  })
  local running = reactor.fork(app.serve, app)
  while app:local_address() == nil do reactor.sleep(0.01) end
  local base = "http://127.0.0.1:" .. app:local_address().port
  local client <close> = http.Client()

  -- A body within the limit is served as usual.
  local added = client:post(base .. "/authors", { name = "Frank Herbert" })
  print(added.status, pretty(added:read_json()))
  -- Prints: 201	{
  --   "id": 1,
  --   "name": "Frank Herbert"
  -- }

  -- A body over 120 bytes is refused before the action runs.
  local too_big = client:post(base .. "/authors", { name = ("x"):rep(200) })
  print(too_big.status, too_big.fields:get("Content-Type"))
  -- Prints: 413	application/problem+json
  print(pretty(too_big:read_json()))
  -- Prints: {
  --   "detail": "The request content exceeds the limit of the server.",
  --   "status": 413,
  --   "title": "Content Too Large",
  --   "type": "about:blank"
  -- }

  -- A client that starts a request head and stops: after `head_timeout`
  -- (1 second here) the server answers 408 and closes the connection.
  local slow <close> = net.connect("127.0.0.1", app:local_address().port)
  slow:write("GET /books HTTP/1.1\r\nHost: bookshelf\r\n")
  local answer = assert(slow:read())
  print((answer:match("^[^\r\n]*")))
  -- Prints: HTTP/1.1 408 Request Timeout

  app:shutdown()
  reactor.join(running)
end)
