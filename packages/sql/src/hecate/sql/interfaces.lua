-- The interfaces every driver implements (data-access.md, "hecate.sql - interfaces"); conformance is checked
-- when a class is finalised.
global <const> require

local core = require("hecate.core")

--- A connection factory for one database engine. `connect` accepts a URL or a table of options and returns a
--- `Connection`; `descriptor` reports `{ dialect, version, capabilities }`.
---@class hecate.sql.Driver
--- Opens a session; `target` is a URL or a table of options. The bound is that of the drivers of Hecate; another implementation states its own.
--- Complexity: time O(n), space O(n)
--- n size of the target and the options
---@field connect fun(self: hecate.sql.Driver, target: string|table): hecate.sql.Connection
--- Reports `{ dialect, version, capabilities }`. The bound is that of the drivers of Hecate; another implementation states its own.
--- Complexity: time O(1), space O(1)
---@field descriptor fun(self: hecate.sql.Driver): table
local Driver = core.interface("Driver", { "connect", "descriptor" })

--- One open session. `execute` and `query` take a statement with uniform placeholders and parameters;
--- `transaction(fn)` runs `fn` in a transaction (a savepoint when already inside one); a connection is `<close>`-able.
---@class hecate.sql.Connection
--- Optional liveness check, used by the pool before lending. The bound is that of the drivers of Hecate; another implementation states its own.
--- Complexity: time O(1), space O(1)
---@field ping? fun(self: hecate.sql.Connection): boolean
--- Optional: restores the session state when the pool takes the connection back. The bound is that of the drivers of Hecate; another implementation states its own.
--- The fake driver of tests also scans its scripted responses.
--- Complexity: time O(q), space O(1)
--- q number of server events waiting to be handled (PostgreSQL; none for MySQL and SQLite)
---@field reset? fun(self: hecate.sql.Connection)
local Connection = core.interface("Connection",
  { "execute", "query", "prepare", "transaction", "close", "descriptor" })

--- A prepared statement, reusable until closed.
---@class hecate.sql.Statement
local Statement = core.interface("Statement", { "execute", "query", "close" })

--- A transaction in progress: `commit`, `rollback` and `savepoint(name)`.
---@class hecate.sql.Transaction
local Transaction = core.interface("Transaction", { "commit", "rollback", "savepoint" })

return { Driver = Driver, Connection = Connection, Statement = Statement, Transaction = Transaction }
