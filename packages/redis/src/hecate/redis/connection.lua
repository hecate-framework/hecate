-- A connection to a Redis-compatible server: commands, pipelines, transactions.
global <const> require, type, error, pcall, select, ipairs, table, string, tostring, setmetatable

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local resp = require("hecate.redis.resp")
local errors = require("hecate.redis.errors")

local RedisError = errors.RedisError
local ArgumentError = core.ArgumentError
local StateError = core.StateError

-- Seconds a reply may take to finish arriving once its first bytes came, for the replies read under a shield.
local REPLY_SHIELD = 30

--- A stream wrapper with one chunk of pushback, so a computation can wait for the first bytes of a reply (cancellable,
--- nothing is lost) and then read the whole reply without being cancelled in its middle.
---@param inner hecate.net.Stream
local function pushback(inner)
  local wrapper = { pending = nil }
  function wrapper.read(_, max)
    local data = wrapper.pending
    if data ~= nil then wrapper.pending = nil return data end
    return inner:read(max)
  end
  function wrapper.write(_, data) return inner:write(data) end
  function wrapper.close() inner:close() end
  function wrapper.is_closed() return inner:is_closed() end
  return wrapper
end

--- A connection. Concurrent computations may share one: each exchange (a command, a pipeline, a transaction) holds the
--- connection until its replies are read, so replies always match their requests. An exchange that is cancelled or
--- fails at the transport level closes the connection, because the stream can no longer be matched to requests.
---@class hecate.redis.Connection
---@overload fun(stream: hecate.net.Stream, options: table): hecate.redis.Connection
local Connection = core.class("Connection")

--- Wraps a connected `stream` (made by `redis.connect`).
--- Complexity: time O(1), space O(1)
---@param stream hecate.net.Stream
---@param options { protocol: integer, on_push?: fun(push: hecate.redis.Push), limits?: table }
function Connection:init(stream, options)
  self._inner = stream
  self._stream = pushback(stream)
  self._reader = net.BufferedReader(self._stream)
  self._lock = reactor.Mutex()
  self._protocol = options.protocol
  self._on_push = options.on_push
  self._limits = options.limits
  self._closed = false
  self._subscribed = false
end

--- The protocol version in use: 3, or 2 when the server did not accept `HELLO 3`.
--- Complexity: time O(1), space O(1)
---@return integer version
function Connection:protocol() return self._protocol end

--- Whether the connection is closed.
--- Complexity: time O(1), space O(1)
---@return boolean
function Connection:is_closed() return self._closed end

--- Closes the connection (idempotent, never suspends).
--- Complexity: time O(1), space O(1)
function Connection:close()
  if self._closed then return end
  self._closed = true
  self._inner:close()
end

function Connection:__close() self:close() end

function Connection:_check()
  if self._closed then error(StateError("redis: the connection is closed"), 0) end
  if self._subscribed then error(StateError("redis: the connection is in subscription mode; use its Subscription"), 0) end
end

-- Reads `count` replies (skipping the push messages that come between them).
function Connection:_read_replies(count)
  local replies = {}
  while #replies < count do
    local value, is_push = resp.decode(self._reader, self._limits)
    if is_push then
      if self._on_push then self._on_push(value) end
    else
      replies[#replies + 1] = value == nil and resp.null or value
    end
  end
  return replies
end

-- One exchange: writes `wire`, reads `count` replies. `resp.null` stands for a null reply.
function Connection:_exchange(wire, count)
  self:_check()
  local permit <close> = self._lock:lock()
  self:_check()
  local ok, result = pcall(function()
    self._stream:write(wire)
    return self:_read_replies(count)
  end)
  if not ok then
    self:close()
    error(result, 0)
  end
  return result
end

-- Commands whose replies do not follow one reply per request: they would desynchronise the connection.
local DENIED = {
  SUBSCRIBE = "Connection:subscribe", PSUBSCRIBE = "Connection:subscribe", SSUBSCRIBE = "Connection:subscribe",
  UNSUBSCRIBE = "Subscription", PUNSUBSCRIBE = "Subscription", SUNSUBSCRIBE = "Subscription",
  MONITOR = "a connection of its own", PSYNC = "a connection of its own", SYNC = "a connection of its own",
  MULTI = "Connection:transaction", EXEC = "Connection:transaction", DISCARD = "Connection:transaction",
}

local function check_command(args)
  local name = args[1]
  if type(name) == "string" then
    name = name:upper()
    local instead = DENIED[name]
    if instead == nil and name == "CLIENT" and type(args[2]) == "string" and args[2]:upper() == "REPLY" then instead = "nothing: it breaks reply matching" end
    if instead then error(ArgumentError(("redis: %s cannot be sent as a plain command (use %s)"):format(name, instead)), 0) end
  end
end

local function name_of(args) return type(args[1]) == "string" and args[1]:upper() or "?" end

local function raised(reply, command)
  reply.context = reply.context or {}
  reply.context.command = reply.context.command or command
  return reply
end

local function unwrap(value) if value == resp.null then return nil end return value end

--- Runs one command and returns its reply (*suspends*). A server error reply is raised as `RedisError`. A null
--- reply is `nil`; inside an aggregate it is `redis.null`. The message of the error is the text of the server, which
--- may repeat arguments of the command: log `context.kind` and `context.command`, not the message.
--- Complexity: time O(n + m), space O(n + m)
--- n bytes of the command
--- m size of the reply, bytes and elements
---@async
---@param ... string|number  the command name and its arguments
---@return any reply
function Connection:command(...)
  return self:call(table.pack(...))
end

--- As `command`, with the arguments in a list.
--- Complexity: time O(n + m), space O(n + m)
--- n bytes of the command
--- m size of the reply, bytes and elements
---@async
---@param args (string|number)[]
---@return any reply
function Connection:call(args)
  check_command(args)
  local wire = resp.encode(args)
  local reply = self:_exchange(wire, 1)[1]
  if core.is_instance_of(reply, RedisError) then error(raised(reply, name_of(args)), 0) end
  return unwrap(reply)
end

---@class hecate.redis.Pipeline
---@field _commands (string|number)[][]
local Pipeline = core.class("Pipeline")
--- Creates an empty pipeline (made by `Connection:pipeline` and `Connection:transaction`).
--- Complexity: time O(1), space O(1)
function Pipeline:init() self._commands = {} end

--- Queues a command. Returns the pipeline.
--- Complexity: time O(n), space O(n)
--- n bytes of the command
---@param ... string|number
---@return hecate.redis.Pipeline
function Pipeline:command(...)
  local args = table.pack(...)
  check_command(args)
  resp.encode(args) -- validates now, so the error points at the queuing line
  self._commands[#self._commands + 1] = args
  return self
end

--- Number of queued commands.
--- Complexity: time O(1), space O(1)
---@return integer
function Pipeline:length() return #self._commands end

core.finalise(Pipeline)

local function encode_all(commands)
  local parts = {}
  for i, args in ipairs(commands) do parts[i] = resp.encode(args) end
  return table.concat(parts)
end

--- Sends several commands in one write and reads all their replies (*suspends*). `fn(pipeline)` queues the commands.
--- Returns the list of replies in order; a server error is a `RedisError` value at its position (the other commands
--- ran), a null reply is `redis.null`. Nothing is sent when `fn` queues nothing. Calls `fn` once.
--- Complexity: time O(n + m), space O(n + m)
--- n bytes of all the commands
--- m size of all the replies, bytes and elements
---@async
---@param fn fun(pipeline: hecate.redis.Pipeline)
---@return any[] replies
function Connection:pipeline(fn)
  local pipeline = Pipeline()
  fn(pipeline)
  local commands = pipeline._commands
  if #commands == 0 then return {} end
  local replies = self:_exchange(encode_all(commands), #commands)
  for i, reply in ipairs(replies) do
    if core.is_instance_of(reply, RedisError) then raised(reply, name_of(commands[i])) end
  end
  return replies
end

--- Runs the commands queued by `fn(transaction)` atomically: `MULTI`, the commands and `EXEC` go in one write
--- (*suspends*). Returns the list of their replies (an error of one command is a `RedisError` value in the list: Redis
--- does not roll back). Raises `RedisError` when a command was refused at queuing time (`EXECABORT`), and
--- `TransactionAbortedError` when `EXEC` returned null because a watched key changed. To use `WATCH`, send it with
--- `command` on a connection no other computation uses, before this call: it is cleared by `EXEC`. Calls `fn` once.
--- Complexity: time O(n + m), space O(n + m)
--- n bytes of all the commands
--- m size of all the replies, bytes and elements
---@async
---@param fn fun(transaction: hecate.redis.Pipeline)
---@return any[] replies
function Connection:transaction(fn)
  local pipeline = Pipeline()
  fn(pipeline)
  local commands = pipeline._commands
  if #commands == 0 then return {} end
  local all = { { "MULTI" } }
  for _, args in ipairs(commands) do all[#all + 1] = args end
  all[#all + 1] = { "EXEC" }
  local replies = self:_exchange(encode_all(all), #all)
  local exec = replies[#replies]
  if core.is_instance_of(exec, RedisError) then error(raised(exec, "EXEC"), 0) end
  if exec == resp.null then
    error(errors.TransactionAbortedError({ message = "redis: the transaction was aborted (a watched key changed)" }), 0)
  end
  for i, reply in ipairs(exec) do
    if core.is_instance_of(reply, RedisError) then raised(reply, name_of(commands[i])) end
  end
  return exec
end

local MESSAGE_KINDS = { message = true, pmessage = true, smessage = true }
local ACK_KINDS = { subscribe = true, unsubscribe = true, psubscribe = true, punsubscribe = true, ssubscribe = true, sunsubscribe = true }

--- A subscription: the connection in subscription mode. It owns the connection until `close`.
---@class hecate.redis.Subscription
local Subscription = core.class("Subscription")

--- Creates the subscription that takes over `connection` (made by `Connection:subscribe`).
--- Complexity: time O(1), space O(1)
---@param connection hecate.redis.Connection
function Subscription:init(connection)
  self._connection = connection
  self._count = 0
  self._receive_lock = reactor.Mutex() -- one `next` at a time: two readers would split a reply
  self._send_lock = reactor.Mutex()
end

--- Normalises a decoded push (RESP3) or array (RESP2) to a message table, or nil for an acknowledgement.
function Subscription:_normalise(value)
  local items = value.items or value
  local kind = items[1]
  if type(kind) ~= "string" then return nil end
  if ACK_KINDS[kind] then
    local count = items[3]
    if type(count) == "number" then self._count = count end
    return nil
  end
  if kind == "pmessage" then
    return { kind = kind, pattern = items[2], channel = items[3], payload = items[4] }
  elseif MESSAGE_KINDS[kind] then
    return { kind = kind, channel = items[2], payload = items[3] }
  end
  return nil
end

--- Waits for the next message (*suspends*). Returns `{ kind, channel, payload, pattern? }` (`kind`: `message` or
--- `pmessage`), or nil when the subscription is closed. Cancelling the wait (a deadline) loses nothing and keeps the
--- subscription usable. Computations that wait at the same time are served one after the other, one message each.
--- Complexity: time O(m), space O(m)
--- m size of the replies read before and with the message, bytes and elements
---@async
---@return { kind: string, channel: string, payload: string, pattern?: string }? message
function Subscription:next()
  local connection = self._connection
  local permit <close> = self._receive_lock:lock()
  while true do
    if connection._closed then return nil end
    local wrapper = connection._stream
    if connection._reader:buffered() == 0 and wrapper.pending == nil then
      local ok, chunk = pcall(connection._inner.read, connection._inner)
      if not ok then
        if core.is_instance_of(chunk, core.CancellationError) or core.is_instance_of(chunk, core.DeadlineExceededError) then
          error(chunk, 0)
        end
        if connection._closed then return nil end -- `close` ended the read
        connection:close()
        error(chunk, 0)
      end
      if chunk == nil then connection:close() return nil end
      wrapper.pending = chunk
    end
    local ok, value = pcall(reactor.shield, REPLY_SHIELD, resp.decode, connection._reader, connection._limits)
    if not ok then
      if connection._closed then return nil end
      connection:close()
      error(value, 0)
    end
    if core.is_instance_of(value, RedisError) then error(value, 0) end
    local message = value and self:_normalise(value)
    if message then return message end
  end
end

--- Iterates the messages until the subscription is closed: `for message in subscription:messages() do`.
--- Complexity: time O(1), space O(1)
---@return fun(): table?
function Subscription:messages()
  return function() return self:next() end
end

function Subscription:_send(name, names)
  if #names == 0 then error(ArgumentError("redis: " .. name:lower() .. " needs at least one name"), 0) end
  local args = { name }
  for _, n in ipairs(names) do args[#args + 1] = n end
  local wire = resp.encode(args)
  local connection = self._connection
  local permit <close> = self._send_lock:lock()
  local ok, err = pcall(connection._stream.write, connection._stream, wire)
  if not ok then connection:close() error(err, 0) end -- a partial frame may be in the stream
end

--- Subscribes to more channels (*suspends*; the acknowledgement is consumed by `next`).
--- Complexity: time O(n), space O(n)
--- n bytes of the names
---@async
---@param channels string[]
function Subscription:subscribe(channels) self:_send("SUBSCRIBE", channels) end
--- Subscribes to more patterns (*suspends*).
--- Complexity: time O(n), space O(n)
--- n bytes of the names
---@async
---@param patterns string[]
function Subscription:psubscribe(patterns) self:_send("PSUBSCRIBE", patterns) end
--- Unsubscribes from channels (*suspends*).
--- Complexity: time O(n), space O(n)
--- n bytes of the names
---@async
---@param channels string[]
function Subscription:unsubscribe(channels) self:_send("UNSUBSCRIBE", channels) end
--- Unsubscribes from patterns (*suspends*).
--- Complexity: time O(n), space O(n)
--- n bytes of the names
---@async
---@param patterns string[]
function Subscription:punsubscribe(patterns) self:_send("PUNSUBSCRIBE", patterns) end

--- Number of subscriptions (channels and patterns) as last acknowledged by the server.
--- Complexity: time O(1), space O(1)
---@return integer
function Subscription:count() return self._count end

--- Closes the subscription and its connection (idempotent).
--- Complexity: time O(1), space O(1)
function Subscription:close() self._connection:close() end
function Subscription:__close() self:close() end
--- Whether the subscription is closed.
--- Complexity: time O(1), space O(1)
---@return boolean
function Subscription:is_closed() return self._connection._closed end

core.finalise(Subscription)

--- Puts the connection in subscription mode on `channels` and `patterns` (*suspends*). The connection then belongs to
--- the returned `Subscription`; open another connection for commands.
--- Complexity: time O(n), space O(n)
--- n bytes of the channel and pattern names
---@async
---@param channels? string[]
---@param patterns? string[]
---@return hecate.redis.Subscription
function Connection:subscribe(channels, patterns)
  self:_check()
  channels, patterns = channels or {}, patterns or {}
  if #channels + #patterns == 0 then error(ArgumentError("redis: subscribe needs at least one channel or pattern"), 0) end
  local permit <close> = self._lock:lock()
  self:_check()
  self._subscribed = true
  local subscription = Subscription(self)
  local ok, err = pcall(function()
    if #channels > 0 then subscription:subscribe(channels) end
    if #patterns > 0 then subscription:psubscribe(patterns) end
  end)
  if not ok then self:close() error(err, 0) end
  return subscription
end

return core.finalise(Connection)
