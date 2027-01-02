-- Database fixtures for test cases (testing.md, "Fixtures"): a transaction per test, rolled back after it, and a
-- schema per worker process of a parallel run. They need no dependency on `hecate.test`: a case is a class whose
-- `set_up` and `tear_down` methods the fixture wraps.
global <const> require, type, error, pcall, tostring

local core = require("hecate.core")
local transactions = require("hecate.sql.transaction")

---@class hecate.sql.fixture
local M = {}

--- Options of `transactional`.
---@class hecate.sql.FixtureOptions
---@field connect async fun(self: table): table  returns the connection of the test (opened, or taken from a pool)
---@field release? async fun(self: table, connection: table)  gives the connection back after the rollback (default: `connection:close()` when it has one)
---@field field? string  the field of the test instance that holds the connection (default `"connection"`)
---@field transaction? hecate.sql.TransactionOptions  isolation level of the test transaction

--- Makes every test of `case` run inside a transaction that is rolled back after the test, whatever its outcome,
--- so a test never sees the rows of another. `set_up` and `tear_down` the case already has still run: the
--- transaction opens before the former and closes after the latter. Code under test that calls `sql.transaction`
--- on the same connection gets savepoints, so it still rolls back with the test.
---
--- Raises `hecate.core.ArgumentError` when `options.connect` is not a function.
--- Complexity: time O(1), space O(1)
---@param case table  a case (`test.Case(...)`), before it is returned from its file
---@param options hecate.sql.FixtureOptions
---@return table case  the same case
function M.transactional(case, options)
  if type(options) ~= "table" or type(options.connect) ~= "function" then
    error(core.ArgumentError("sql.fixture.transactional: options.connect must be a function returning a connection"), 2)
  end
  ---@cast case hecate.test.Case
  local field = options.field or "connection"
  local inner_set_up, inner_tear_down = case.set_up, case.tear_down
  local finish_key = "_sql_fixture_finish"
  --- Rolls the transaction of the test back and gives the connection back.
  local function end_test(self)
    local finish, connection = self[finish_key], self[field]
    self[finish_key], self[field] = nil, nil
    local rolled, rollback_failure = pcall(finish, "rollback")
    local released, release_failure = true, nil
    if connection ~= nil then
      if options.release then released, release_failure = pcall(options.release, self, connection)
      elseif type(connection.close) == "function" then released, release_failure = pcall(connection.close, connection) end
    end
    if not rolled then error(rollback_failure, 0) end
    if not released then error(release_failure, 0) end
  end
  case.set_up = function(self)
    local connection = options.connect(self)
    self[field] = connection
    self[finish_key] = transactions.open(connection, options.transaction)
    if not inner_set_up then return end
    local ok, failure = pcall(inner_set_up, self)
    if not ok then
      -- the runner calls no `tear_down` after a failed `set_up`: end the transaction and release here
      pcall(end_test, self)
      error(failure, 0)
    end
  end
  case.tear_down = function(self)
    local ok, failure
    if inner_tear_down then ok, failure = pcall(inner_tear_down, self) else ok = true end
    local ended, end_failure = pcall(end_test, self)
    if not ok then error(failure, 0) end
    if not ended then error(end_failure, 0) end
  end
  return case
end

--- The name of the schema a worker process uses, so workers that share a database never see each other's tables
--- (one schema per worker process, `test.run_parallel`): `<base>_<worker>`, the worker being any identifier that is unique
--- among the workers (the reactor has no call for the process id yet, so the caller gives it). The name is an identifier of letters, digits and `_`.
---
--- Raises `hecate.core.ArgumentError` for a `base` that is not such an identifier.
--- Complexity: time O(n), space O(n)
--- n length of the two names
---@param base string  for example `"app_test"`
---@param worker string|integer  for example the process id
---@return string name
function M.worker_schema(base, worker)
  if type(base) ~= "string" or not base:match("^[%a_][%w_]*$") then
    error(core.ArgumentError("sql.fixture.worker_schema: base is an identifier of letters, digits and _"), 2)
  end
  worker = tostring(worker)
  if not worker:match("^%w+$") then
    error(core.ArgumentError("sql.fixture.worker_schema: worker is letters and digits"), 2)
  end
  return base .. "_" .. worker
end

--- Creates the schema of the worker on `connection`, makes it the current one for the connection, and returns its
--- name and a function that drops it. The statements are those of PostgreSQL (`CREATE SCHEMA`, `SET search_path`,
--- `DROP SCHEMA ... CASCADE`): MySQL, MariaDB and SQLite do not accept them.
--- Complexity: time O(n), space O(n)
--- n length of the two names
---@param connection { execute: fun(self, text: string) }
---@param base string
---@param worker string|integer
---@return string name
---@return fun() drop
function M.create_worker_schema(connection, base, worker)
  local name = M.worker_schema(base, worker)
  connection:execute("CREATE SCHEMA " .. name)
  connection:execute("SET search_path TO " .. name)
  return name, function() connection:execute("DROP SCHEMA " .. name .. " CASCADE") end
end

return M
