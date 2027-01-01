-- An in-memory driver for tests (data-access.md, "hecate.sql"): it opens no socket and understands no SQL. It records
-- every statement with its bound parameters and answers from responses the test scripted, so the interfaces, the pool,
-- the transactions and the instrumentation are testable without a database. It also serves as the reference
-- implementation of the interfaces that `hecate.sql.conformance` checks.
global <const> require, type, error, pcall, table, ipairs, pairs

local core = require("hecate.core")
local ResultSet = require("hecate.sql.result_set")
local transactions = require("hecate.sql.transaction")
local interfaces = require("hecate.sql.interfaces")
local dialect = require("hecate.sql.dialect")

--- One statement received by a fake connection.
---@class hecate.sql.FakeStatementRecord
---@field text string
---@field parameters any[]

--- A prepared statement of a fake connection.
---@class hecate.sql.FakeStatement
local FakeStatement = core.class("FakeStatement", nil, { implements = { interfaces.Statement } })

--- Binds the statement to `connection` for the statement `text`.
--- Complexity: time O(1), space O(1)
---@param connection hecate.sql.FakeConnection
---@param text string
function FakeStatement:init(connection, text)
  self._connection, self._text, self._closed = connection, text, false
end

--- Runs the prepared statement.
--- Complexity: time O(r * n), space O(1)
--- r number of scripted responses
--- n length of the statement
---@param parameters? any[]
---@return hecate.sql.ResultSet
function FakeStatement:execute(parameters)
  if self._closed then error(core.StateError("sql.FakeStatement: the statement is closed"), 2) end
  return self._connection:execute(self._text, parameters)
end

--- Runs the prepared statement.
--- Complexity: time O(r * n), space O(1)
--- r number of scripted responses
--- n length of the statement
---@param parameters? any[]
---@return hecate.sql.ResultSet
function FakeStatement:query(parameters)
  if self._closed then error(core.StateError("sql.FakeStatement: the statement is closed"), 2) end
  return self._connection:query(self._text, parameters)
end

--- Closes the statement; executing it afterwards raises a `StateError`.
--- Complexity: time O(1), space O(1)
function FakeStatement:close() self._closed = true end

--- A connection of the fake driver.
---@class hecate.sql.FakeConnection
---@field statements hecate.sql.FakeStatementRecord[]  what was sent, in order
---@field closed boolean
---@field resets integer  how many times the pool reset it
local FakeConnection = core.class("FakeConnection", nil, { implements = { interfaces.Connection } })

--- Opens a connection of `driver`, with no statement recorded.
--- Complexity: time O(1), space O(1)
---@param driver hecate.sql.FakeDriver
function FakeConnection:init(driver)
  self._driver, self.statements, self.closed, self.resets = driver, {}, false, 0
end

function FakeConnection:_send(text, parameters)
  if self.closed then error(core.StateError("sql.FakeConnection: the connection is closed"), 3) end
  self.statements[#self.statements + 1] = { text = text, parameters = parameters or {} }
  for _, response in ipairs(self._driver._responses) do
    if text:find(response.pattern) then
      local value = response.value
      if type(value) == "function" then value = value(text, parameters or {}) end
      if core.is_instance_of(value, core.Error) then error(value, 0) end
      return value
    end
  end
  return ResultSet({ columns = {}, rows = {} })
end

--- Sends a statement, or translates an expression tree (`hecate.query`) with the dialect of the descriptor and sends the
--- result (`hecate.sql.dialect`): the text and the bound parameters are recorded.
--- Complexity: time O(r * n), space O(1)
--- r number of scripted responses
--- n length of the statement
---@param text string|hecate.query.Node
---@param parameters? any[]
---@return hecate.sql.ResultSet
function FakeConnection:execute(text, parameters)
  if dialect.is_expression(text) then return dialect.run(self, text --[[@as hecate.query.Node]], "execute") end
  return self:_send(text --[[@as string]], parameters)
end

--- As `execute`.
--- Complexity: time O(r * n), space O(1)
--- r number of scripted responses
--- n length of the statement
---@param text string|hecate.query.Node
---@param parameters? any[]
---@return hecate.sql.ResultSet
function FakeConnection:query(text, parameters)
  if dialect.is_expression(text) then return dialect.run(self, text --[[@as hecate.query.Node]], "query") end
  return self:_send(text --[[@as string]], parameters)
end

--- A statement of this connection for `text`.
--- Complexity: time O(1), space O(1)
---@param text string
---@return hecate.sql.FakeStatement
function FakeConnection:prepare(text) return FakeStatement(self, text) end

--- Runs `fn(tx)` in a transaction (`sql.transaction`): a savepoint when already inside one.
--- Complexity: time O(1), space O(1)
---@param fn fun(tx: hecate.sql.TransactionHandle): any
---@param options? hecate.sql.TransactionOptions
---@return any
function FakeConnection:transaction(fn, options) return transactions.transaction(self, fn, options) end

--- The descriptor of the driver.
--- Complexity: time O(1), space O(1)
---@return table
function FakeConnection:descriptor() return self._driver:descriptor() end

--- The pool calls it when the connection comes back: a transaction left open is rolled back.
--- Complexity: time O(r * n), space O(1)
--- r number of scripted responses
--- n length of the statement
function FakeConnection:reset()
  self.resets = self.resets + 1
  if transactions.depth(self) > 0 then self:execute("ROLLBACK") end
end

--- Whether the connection is usable (the pool's health check).
--- Complexity: time O(1), space O(1)
---@return boolean
function FakeConnection:ping() return not self.closed end

--- Closes the connection; closing twice is allowed.
--- Complexity: time O(1), space O(1)
function FakeConnection:close() self.closed = true end

function FakeConnection:__close() self:close() end

--- The fake driver. `connect` returns a `FakeConnection`; `respond` scripts what statements matching a pattern answer.
---@class hecate.sql.FakeDriver
---@field connections hecate.sql.FakeConnection[]  every connection opened, in order
---@overload fun(options?: { dialect?: string, fail_connect?: boolean }): hecate.sql.FakeDriver
local FakeDriver = core.class("FakeDriver", nil, { implements = { interfaces.Driver } })

--- Creates the driver; `dialect` is the dialect it reports, `fail_connect` makes `connect` fail.
--- Complexity: time O(1), space O(1)
---@param options? { dialect?: string, fail_connect?: boolean }
function FakeDriver:init(options)
  options = options or {}
  self._dialect, self._fail_connect = options.dialect or "fake", options.fail_connect == true
  self._responses, self.connections = {}, {}
end

--- Scripts the answer to the statements whose text matches the Lua `pattern`: a `ResultSet`, an error to raise, or a
--- function `(text, parameters)` returning one of them. The first matching rule wins.
--- Complexity: time O(1) amortised, space O(1)
---@param pattern string
---@param value hecate.sql.ResultSet|hecate.core.Error|fun(text: string, parameters: any[]): any
function FakeDriver:respond(pattern, value)
  self._responses[#self._responses + 1] = { pattern = pattern, value = value }
end

--- Opens and records a connection.
--- Complexity: time O(1) amortised, space O(1)
---@param target string|table  ignored
---@return hecate.sql.FakeConnection
function FakeDriver:connect(target)
  if self._fail_connect then
    error(require("hecate.sql.errors").ConnectionError("sql.FakeDriver: cannot connect"), 2)
  end
  local connection = FakeConnection(self)
  self.connections[#self.connections + 1] = connection
  return connection
end

--- `{ dialect, version, capabilities }`.
--- Complexity: time O(1), space O(1)
---@return { dialect: string, version: string, capabilities: table }
function FakeDriver:descriptor()
  local ok, descriptor = pcall(require("hecate.sql.dialect").describe, self._dialect, "0", { returning = false })
  if ok then return descriptor end
  return { dialect = self._dialect, version = "0", capabilities = { returning = false } } -- a name without translator
end

return { FakeDriver = core.finalise(FakeDriver), FakeConnection = core.finalise(FakeConnection),
  FakeStatement = core.finalise(FakeStatement) }
