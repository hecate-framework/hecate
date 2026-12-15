-- The interfaces every driver implements (data-access.md, "hecate.sql - interfaces"); conformance is checked
-- when a class is finalised.
global <const> require

local core = require("hecate.core")

--- A connection factory for one database engine. `connect` accepts a URL or a table of options and returns a
--- `Connection`; `descriptor` reports `{ dialect, version, capabilities }`.
---@class hecate.sql.Driver
---@field connect fun(self: hecate.sql.Driver, target: string|table): hecate.sql.Connection
---@field descriptor fun(self: hecate.sql.Driver): table
local Driver = core.interface("Driver", { "connect", "descriptor" })

--- One open session. `execute` and `query` take a statement with uniform placeholders and parameters;
--- `transaction(fn)` runs `fn` in a transaction (a savepoint when already inside one); a connection is `<close>`-able.
---@class hecate.sql.Connection
---@field ping? fun(self: hecate.sql.Connection): boolean  optional liveness check, used by the pool before lending
---@field reset? fun(self: hecate.sql.Connection)  optional, restores the session state when the pool takes the connection back
local Connection = core.interface("Connection",
  { "execute", "query", "prepare", "transaction", "close", "descriptor" })

--- A prepared statement, reusable until closed.
---@class hecate.sql.Statement
local Statement = core.interface("Statement", { "execute", "query", "close" })

--- A transaction in progress: `commit`, `rollback` and `savepoint(name)`.
---@class hecate.sql.Transaction
local Transaction = core.interface("Transaction", { "commit", "rollback", "savepoint" })

return { Driver = Driver, Connection = Connection, Statement = Statement, Transaction = Transaction }
