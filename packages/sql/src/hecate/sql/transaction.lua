-- Transactions and savepoints over any connection that offers `execute(text)` (data-access.md, "hecate.sql").
-- The outermost `transaction` sends BEGIN and COMMIT or ROLLBACK; a nested one sends SAVEPOINT, RELEASE and
-- ROLLBACK TO. The depth is kept per connection, so a connection shared by two computations must not be used
-- by both inside a transaction (a pool lends it to one at a time).
global <const> require, type, error, pcall, tostring, table

local core = require("hecate.core")
local errors = require("hecate.sql.errors")

local TransactionError = errors.TransactionError

local ISOLATION = {
  ["read uncommitted"] = "READ UNCOMMITTED", ["read committed"] = "READ COMMITTED",
  ["repeatable read"] = "REPEATABLE READ", serializable = "SERIALIZABLE",
}

--- Options of a transaction.
---@class hecate.sql.TransactionOptions
---@field isolation? "read uncommitted"|"read committed"|"repeatable read"|"serializable"  outermost transaction only
---@field read_only? boolean  outermost transaction only

--- One transaction (or savepoint) in progress, lent to the function given to `transaction`.
---@class hecate.sql.TransactionHandle
---@field isolation? string
---@field read_only boolean
---@field depth integer  1 for the outermost transaction, more for savepoints
---@field private _connection table
---@field done? "commit"|"rollback"
---@overload fun(connection: table, depth: integer, options: hecate.sql.TransactionOptions): hecate.sql.TransactionHandle
local Handle = core.class("TransactionHandle")

--- Creates the handle of a transaction at `depth` on `connection`, with the given `options`.
---@param connection table
---@param depth integer
---@param options hecate.sql.TransactionOptions
function Handle:init(connection, depth, options)
  self._connection, self.depth = connection, depth
  self.isolation, self.read_only = options.isolation, options.read_only == true
end

local states = core.weak_table("k") -- connection -> { depth = n, counter = n }

local function state_of(connection)
  local state = states[connection]
  if not state then
    state = { depth = 0, counter = 0 }
    states[connection] = state
  end
  return state
end

local function quote_name(name)
  if type(name) ~= "string" or not name:match("^[%a_][%w_]*$") then
    error(core.ArgumentError("sql.transaction: a savepoint name is an identifier of letters, digits and _"), 3)
  end
  return name
end

local function check_open(handle)
  if handle.done then
    error(TransactionError({ message = "the transaction is already finished" }), 3)
  end
end

--- Commits the transaction now (releases the savepoint when nested). The function given to `transaction` then
--- returns normally; a second `commit` or `rollback` raises `TransactionError`.
function Handle:commit()
  check_open(self)
  self.done = "commit"
end

--- Rolls the transaction back now (to the savepoint when nested), whatever `fn` returns.
function Handle:rollback()
  check_open(self)
  self.done = "rollback"
end

--- Creates a savepoint and returns a function that rolls back to it. Savepoints are released with the
--- transaction.
---@param name string  an identifier
---@return fun() rollback_to
function Handle:savepoint(name)
  check_open(self)
  quote_name(name)
  self._connection:execute("SAVEPOINT " .. name)
  return function()
    check_open(self)
    self._connection:execute("ROLLBACK TO SAVEPOINT " .. name)
  end
end

local function begin_text(options, depth, savepoint)
  if depth > 0 then return "SAVEPOINT " .. savepoint end
  local text = "BEGIN"
  if options.isolation then
    local level = ISOLATION[options.isolation]
    if not level then
      error(core.ArgumentError(("sql.transaction: unknown isolation level %q"):format(tostring(options.isolation))), 3)
    end
    text = text .. " ISOLATION LEVEL " .. level
  end
  if options.read_only then text = text .. (options.isolation and ", READ ONLY" or " READ ONLY") end
  return text
end

--- Runs `fn(tx)` in a transaction on `connection`: committed when `fn` returns, rolled back when it raises (the
--- error is raised again unchanged). Inside a transaction, a new call creates a savepoint, so a failure rolls back
--- only the nested part. `tx:rollback()` rolls back without an error.
---
--- Raises `hecate.core.ArgumentError` for an unknown isolation level.
---@param connection { execute: fun(self, text: string, parameters?: any) }
---@param fn fun(tx: hecate.sql.TransactionHandle): any, ...  the work
---@param options? hecate.sql.TransactionOptions
---@return any ...  the results of `fn`
local function transaction(connection, fn, options)
  options = options or {}
  local state = state_of(connection)
  local depth = state.depth
  state.counter = state.counter + 1
  local savepoint = "hecate_sp_" .. state.counter
  connection:execute(begin_text(options, depth, savepoint))
  state.depth = depth + 1
  local handle = Handle(connection, depth + 1, options)
  local packed = table.pack(pcall(fn, handle))
  state.depth = depth
  local finish = (packed[1] and handle.done ~= "rollback") and "commit" or "rollback"
  local text
  if depth == 0 then
    text = finish == "commit" and "COMMIT" or "ROLLBACK"
  elseif finish == "commit" then
    text = "RELEASE SAVEPOINT " .. savepoint
  else
    text = "ROLLBACK TO SAVEPOINT " .. savepoint
  end
  handle.done = handle.done or finish
  local ok, failure = pcall(connection.execute, connection, text)
  if finish == "rollback" and depth > 0 then pcall(connection.execute, connection, "RELEASE SAVEPOINT " .. savepoint) end
  if not packed[1] then error(packed[2], 0) end
  if not ok then error(failure, 0) end
  return table.unpack(packed, 2, packed.n)
end

--- Opens a transaction (a savepoint when nested) that outlives the calling function, for a fixture whose set-up
--- and tear-down are separate calls. The returned `finish(action)` ends it: `"rollback"` (the default) or
--- `"commit"`; calling it twice raises `TransactionError`.
---@param connection { execute: fun(self, text: string, parameters?: any) }
---@param options? hecate.sql.TransactionOptions
---@return fun(action?: "commit"|"rollback") finish
local function open(connection, options)
  options = options or {}
  local state = state_of(connection)
  local depth = state.depth
  state.counter = state.counter + 1
  local savepoint = "hecate_sp_" .. state.counter
  connection:execute(begin_text(options, depth, savepoint))
  state.depth = depth + 1
  local finished = false
  return function(action)
    if finished then error(TransactionError({ message = "the transaction is already finished" }), 2) end
    finished = true
    state.depth = depth
    local commit = action == "commit"
    local text
    if depth == 0 then text = commit and "COMMIT" or "ROLLBACK"
    elseif commit then text = "RELEASE SAVEPOINT " .. savepoint
    else text = "ROLLBACK TO SAVEPOINT " .. savepoint end
    connection:execute(text)
    if not commit and depth > 0 then connection:execute("RELEASE SAVEPOINT " .. savepoint) end
  end
end

--- How many transactions (the outermost one and its savepoints) are open on `connection`.
---@param connection table
---@return integer
local function depth(connection)
  local state = states[connection]
  return state and state.depth or 0
end

return { transaction = transaction, open = open, depth = depth, TransactionHandle = core.finalise(Handle) }
