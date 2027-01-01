-- hecate.sql: driver-agnostic SQL interfaces and the translators to each dialect.
global <const> require, pairs

local errors = require("hecate.sql.errors")
local url = require("hecate.sql.url")
local placeholders = require("hecate.sql.placeholders")
local interfaces = require("hecate.sql.interfaces")
local transactions = require("hecate.sql.transaction")
local types = require("hecate.sql.types")

---@class hecate.sql
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field DatabaseError hecate.sql.DatabaseError
---@field ConnectionError hecate.sql.ConnectionError
---@field IntegrityViolationError hecate.sql.IntegrityViolationError
---@field SerializationFailureError hecate.sql.SerializationFailureError
---@field DeadlockDetectedError hecate.sql.DeadlockDetectedError
---@field SyntaxError hecate.sql.SyntaxError
---@field PoolTimeoutError hecate.sql.PoolTimeoutError
---@field TransactionError hecate.sql.TransactionError
---@field InvalidUrlError hecate.sql.InvalidUrlError
---@field TranslationError hecate.sql.TranslationError
---@field dialect hecate.sql.dialect
---@field NULL hecate.sql.Null  SQL `NULL` in tuples and parameters
---@field ResultSet hecate.sql.ResultSet
---@field Driver hecate.sql.Driver
---@field Connection hecate.sql.Connection
---@field Statement hecate.sql.Statement
---@field Transaction hecate.sql.Transaction
---@field Instrumentation hecate.sql.Instrumentation
---@field Pool hecate.sql.Pool
---@field Decimal hecate.sql.Decimal
---@field Date hecate.sql.Date
---@field Timestamp hecate.sql.Timestamp
---@field Uuid hecate.sql.Uuid
---@field TypeMap hecate.sql.TypeMap
---@field fixture hecate.sql.fixture
---@field SqlEvaluator hecate.sql.SqlEvaluator  the translator of a dialect as a `hecate.query.Evaluator` (ADR 0036)
---@field SqlPlan hecate.sql.SqlPlan
---@field evaluator fun(descriptor: { dialect: string, [string]: any }): hecate.sql.SqlEvaluator
---@field FakeDriver hecate.sql.FakeDriver
---@field FakeConnection hecate.sql.FakeConnection
---@field conformance { add: fun(case: table, options: hecate.sql.ConformanceOptions) }
---@field transaction fun(connection: table, fn: (fun(tx: hecate.sql.TransactionHandle): any), options?: hecate.sql.TransactionOptions): any
---@field error_from_sqlstate fun(sqlstate: string|nil, fields?: hecate.sql.NativeErrorFields): hecate.sql.DatabaseError
---@field parse_url fun(url: string): hecate.sql.Url
---@field redact_url fun(url: string): string
---@field translate_placeholders fun(text: string, style: "dollar"|"question"): string, (integer|string)[]
---@field bind fun(order: (integer|string)[], values: table): any[]
local M = {
  dialect = require("hecate.sql.dialect"),
  version = "0.1.0",
  NULL = require("hecate.sql.null"),
  ResultSet = require("hecate.sql.result_set"),
  Instrumentation = require("hecate.sql.instrumentation"),
  Pool = require("hecate.sql.pool"),
  fixture = require("hecate.sql.fixture"),
  conformance = require("hecate.sql.conformance"),
  transaction = transactions.transaction,
  error_from_sqlstate = errors.error_from_sqlstate,
  parse_url = url.parse_url,
  redact_url = url.redact_url,
  translate_placeholders = placeholders.translate_placeholders,
  bind = placeholders.bind,
}
for name, class in pairs(errors) do M[name] = class end
local fake = require("hecate.sql.fake")
M.FakeDriver, M.FakeConnection = fake.FakeDriver, fake.FakeConnection
local evaluator = require("hecate.sql.evaluator")
M.SqlEvaluator, M.SqlPlan = evaluator.SqlEvaluator --[[@as any]], evaluator.SqlPlan --[[@as any]]

--- The translator of a dialect as a `hecate.query.Evaluator` (ADR 0036): `compile(tree)` returns a `SqlPlan`.
--- Complexity: time O(1), space O(1)
---@param descriptor { dialect: string, [string]: any }
---@return hecate.sql.SqlEvaluator
function M.evaluator(descriptor) return evaluator.SqlEvaluator(descriptor) end
for name, class in pairs(types) do M[name] = class end
for name, interface in pairs(interfaces) do M[name] = interface end

return M
