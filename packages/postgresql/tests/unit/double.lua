-- A double of the native module (`native/README.md`) for tests without a server or Rust: it connects the two wake-up
-- sockets with luv, answers each operation at once from `respond`, and records the calls.
local uv = require("luv")

local Double = {}

--- A result of the module, from a list of column names and rows of values.
function Double.result(names, rows, affected)
  local columns, tuples = {}, {}
  for i, name in ipairs(names) do columns[i] = { name = name, type = "text" } end
  for k, row in ipairs(rows or {}) do
    local tuple = {}
    for i, name in ipairs(names) do tuple[i], tuple[name] = row[i], row[i] end
    tuples[k] = tuple
  end
  return { columns = columns, tuples = tuples, affected = affected or 0 }
end

local DEFAULTS = {
  open = function() return { server_version = "16.2", backend_pid = 7, secure = false } end,
  prepare = function() return 0 end,
  copy_in_start = function() return true end,
  copy_in_send = function() return true end,
  copy_in_abort = function() return true end,
  copy_in_finish = function() return 0 end,
  copy_out_start = function() return true end,
  copy_out_read = function() return false end,
  query = function() return Double.result({}) end,
  batch = function() return Double.result({}) end,
  pipeline = function(items)
    local replies = {}
    for i in ipairs(items) do replies[i] = { result = Double.result({}) } end
    return replies
  end,
}

--- `respond(name, ...)` may return the result of the operation, `nil, failure`, `Double.HANG` (no answer until a cancel),
--- or nothing for the default.
Double.HANG = {}

function Double.new(respond)
  local module = { calls = {}, cancels = 0, closed = 0, queued = {} }
  local sockets, pending = {}, nil
  -- The bytes written before a socket is connected: libuv on Windows refuses such a write instead of queueing it.
  local connected, early = {}, { "", "" }

  local function send(i, byte)
    if connected[i] then sockets[i]:write(byte) else early[i] = early[i] .. byte end
  end

  local function answer(value, failure)
    pending = { value, failure }
    send(1, "x")
  end

  function module.open(config, port, constructors)
    module.config, module.constructors = config, constructors
    for i = 1, 2 do
      sockets[i] = uv.new_tcp()
      sockets[i]:connect("127.0.0.1", port, function(failure)
        if failure or sockets[i]:is_closing() then return end
        connected[i] = true
        if early[i] ~= "" then sockets[i]:write(early[i]) end
      end)
    end
    local handle = {}
    function handle:ports() return sockets[1]:getsockname().port, sockets[2]:getsockname().port end
    function handle:take()
      local reply = assert(pending, "take without a completion")
      pending = nil
      return reply[1], reply[2]
    end
    function handle:events()
      local queued = module.queued
      module.queued = {}
      return queued
    end
    function handle:cancel()
      module.cancels = module.cancels + 1
      if module.hanging then
        module.hanging = false
        answer(nil, { kind = "server", sqlstate = "57014", message = "canceling statement" })
      end
      return true
    end
    function handle:close()
      module.closed = module.closed + 1
      for _, socket in ipairs(sockets) do
        if not socket:is_closing() then socket:close() end
      end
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
        if value == nil and failure == nil then value = DEFAULTS[name](...) end
        answer(value, failure)
      end
    end })
    local value, failure
    if respond then value, failure = respond("open", config) end
    if value == nil and failure == nil then value = DEFAULTS.open() end
    answer(value, failure)
    return handle
  end

  --- Sends events to the session, as the module does: one byte when the queue stops being empty.
  function module.emit(...)
    if #module.queued == 0 then send(2, "e") end
    for _, event in ipairs({ ... }) do module.queued[#module.queued + 1] = event end
  end

  return module
end

return Double
