-- How the application listens: the keys of the `http` section of the
-- configuration, and the options of the HTTP server that they become.
local schema = require("hecate.schema")

local serving = {}

-- The keys that the deployment sets, with the values of development. The
-- limit on the content is tighter than the default of the server (1 MiB): a
-- book is a few hundred bytes.
serving.properties = {
  http = schema.default(schema.object({
    host = schema.default(schema.string(), "127.0.0.1"),
    port = schema.default(schema.integer({ minimum = 0, maximum = 65535 }), 8080),
    max_content = schema.default(schema.integer({ minimum = 1 }), 65536),
    max_connections = schema.optional(schema.integer({ minimum = 1 })),
    head_timeout = schema.default(schema.number({ exclusive_minimum = 0 }), 10),
    idle_timeout = schema.default(schema.number({ exclusive_minimum = 0 }), 60),
    -- Paths of two files; when present, the server speaks HTTPS.
    tls = schema.optional(schema.object({
      certificate_file = schema.string(),
      key_file = schema.string(),
    })),
  }), {}),
}

--- Reads a whole file, or raises an error that names it.
---@param path string
---@return string
local function read_file(path)
  local file, message = io.open(path, "rb")
  if file == nil then error("cannot read " .. tostring(message), 0) end
  local text = file:read("a")
  file:close()
  return text
end

--- The options of `hecate.http.Server` for a configuration.
---@param configuration hecate.config.Configuration
---@return hecate.http.ServerOptions
function serving.server_options(configuration)
  local http = configuration:get("http")
  local options = {
    host = http.host,
    port = http.port,
    max_content = http.max_content,
    max_connections = http.max_connections,
    head_timeout = http.head_timeout,
    idle_timeout = http.idle_timeout,
  }
  if http.tls ~= nil then
    options.tls = {
      cert_pem = read_file(http.tls.certificate_file),
      key_pem = read_file(http.tls.key_file),
    }
  end
  return options
end

return serving
