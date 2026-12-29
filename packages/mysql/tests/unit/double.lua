-- A double of the native module (`native/README.md`) for tests without a server or Rust: it connects the wake-up
-- socket with luv, answers each operation at once from `respond`, and records the calls.
local uv = require("luv")

local Double = {}

--- A result of the module, from a list of column names and rows of values.
function Double.result(names, rows, affected, last_insert_id)
  local columns, tuples = {}, {}
  for i, name in ipairs(names) do columns[i] = { name = name, type = "varchar" } end
  for k, row in ipairs(rows or {}) do
    local tuple = {}
    for i, name in ipairs(names) do tuple[i], tuple[name] = row[i], row[i] end
    tuples[k] = tuple
  end
  return { columns = columns, tuples = tuples, affected = affected or 0, last_insert_id = last_insert_id }
end

local DEFAULTS = {
  open = function() return { server_version = "8.4.3", connection_id = 7, secure = false } end,
  prepare = function() return 0 end,
  query = function() return Double.result({}) end,
  batch = function() return Double.result({}) end,
}

--- `respond(name, ...)` may return the result of the operation, `nil, failure`, `Double.HANG` (no answer until a
--- cancel), or nothing for the default.
Double.HANG = {}

function Double.new(respond)
  local module = { calls = {}, cancels = 0, closed = 0 }
  local socket, pending
  -- The bytes written before the socket is connected: libuv on Windows refuses such a write instead of queueing it.
  local connected, early = false, ""

  local function answer(value, failure)
    pending = { value, failure }
    if connected then socket:write("x") else early = early .. "x" end
  end

  function module.open(config, port, constructors)
    module.config, module.constructors = config, constructors
    socket = uv.new_tcp()
    socket:connect("127.0.0.1", port, function(failure)
      if failure or socket:is_closing() then return end
      connected = true
      if early ~= "" then socket:write(early) end
    end)
    local handle = {}
    function handle:port() return socket:getsockname().port end
    function handle:take()
      local reply = assert(pending, "take without a completion")
      pending = nil
      return reply[1], reply[2]
    end
    function handle:cancel()
      module.cancels = module.cancels + 1
      if module.hanging then
        module.hanging = false
        answer(nil, { kind = "server", number = 1317, sqlstate = "70100", message = "Query execution was interrupted" })
      end
      return true
    end
    function handle:close()
      module.closed = module.closed + 1
      if not socket:is_closing() then socket:close() end
    end
    setmetatable(handle, { __index = function(_, name)
      if not DEFAULTS[name] then return nil end
      return function(_, ...)
        module.calls[#module.calls + 1] = { name, ... }
        local value, failure
        if respond then value, failure = respond(name, ...) end
        if value == Double.HANG then
          module.hanging = true
          return
        end
        if value == nil and failure == nil then value = DEFAULTS[name]() end
        answer(value, failure)
      end
    end })
    local value, failure
    if respond then value, failure = respond("open", config) end
    if value == nil and failure == nil then value = DEFAULTS.open() end
    answer(value, failure)
    return handle
  end

  return module
end

return Double
