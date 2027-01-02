-- Instrumentation of the statements of a connection: one debug log event and timing metrics per statement, and a
-- warning above a slow-query threshold (data-access.md, "Instrumentation").
global <const> require, type, error, pcall, pairs, table

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local log = require("hecate.log")

-- Bytes of a statement kept in a log record.
local LOGGED_BYTES = 4096

--- Measures statements. Only the statement text is logged, never the bound parameters (they may hold secrets), and the
--- text only when the logger has debug severity enabled, in the slow-query warning too.
---@class hecate.sql.Instrumentation
---@field private _logger? hecate.log.Logger|fun(): hecate.log.Logger
---@field private _slow number
---@field private _stats { count: integer, errors: integer, slow: integer, total_seconds: number, max_seconds: number }
---@overload fun(options?: hecate.sql.InstrumentationOptions): hecate.sql.Instrumentation
local Instrumentation = core.class("Instrumentation")

--- Options of `Instrumentation`.
---@class hecate.sql.InstrumentationOptions
---@field logger? hecate.log.Logger|fun(): hecate.log.Logger  receives `sql.query` (debug) and `sql.slow_query` (warning); a function is asked at each statement; none: no log
---@field slow_threshold? number  seconds from which a statement is slow (default 1; 0 disables the warning)
---@field on_query? fun(event: hecate.sql.QueryEvent)  called after each statement; its failures are ignored

--- What is reported for one statement.
---@class hecate.sql.QueryEvent
---@field statement string
---@field duration number  seconds, on the clock of the running reactor
---@field ok boolean
---@field slow boolean
---@field error_code? string  the `code` of the failure, when `ok` is false

--- Initialises the instrumentation.
---
--- Raises `hecate.core.ArgumentError` for a negative or non-numeric `slow_threshold`.
--- Complexity: time O(1), space O(1)
---@param options? hecate.sql.InstrumentationOptions
function Instrumentation:init(options)
  options = options or {}
  local slow = options.slow_threshold
  if slow == nil then slow = 1 end
  if type(slow) ~= "number" or slow < 0 then
    error(core.ArgumentError("sql.Instrumentation: slow_threshold must be a number of seconds >= 0"), 2)
  end
  self._logger, self._slow, self._on_query = options.logger, slow, options.on_query
  self._stats = { count = 0, errors = 0, slow = 0, total_seconds = 0, max_seconds = 0 }
end

--- Runs `fn(...)`, the work of one statement, and records its duration and outcome; the results of `fn` are
--- returned, its failure is raised again unchanged.
--- Complexity: time O(1), space O(1)
---@param statement string  the text with its placeholders
---@param fn fun(...): ...
---@param ... any
---@return any ...
function Instrumentation:measure(statement, fn, ...)
  local started = reactor.now()
  local packed = table.pack(pcall(fn, ...))
  local duration = reactor.now() - started
  local ok = packed[1]
  local stats = self._stats
  local slow = self._slow > 0 and duration >= self._slow
  stats.count = stats.count + 1
  stats.total_seconds = stats.total_seconds + duration
  if duration > stats.max_seconds then stats.max_seconds = duration end
  if not ok then stats.errors = stats.errors + 1 end
  if slow then stats.slow = stats.slow + 1 end
  local failure = packed[2]
  local code = not ok and type(failure) == "table" and failure.code or nil
  local event = { statement = statement, duration = duration, ok = ok, slow = slow, error_code = code }
  local logger = self._logger
  if type(logger) == "function" then logger = logger() end
  -- no table is built for a record that the logger would drop
  local debug = logger and (not logger.is_enabled or logger:is_enabled("debug"))
  if logger and (slow or debug) then
    -- the text may hold literals: it is written only where statements are logged at all, at debug severity (OQ-200)
    local text = nil
    if debug then text = #statement > LOGGED_BYTES and statement:sub(1, LOGGED_BYTES) .. "..." or statement end
    local fields = { statement = text, duration_ms = duration * 1000, ok = ok, error_code = code }
    -- the statement has run: a failure of the logger must not turn it into a failed one
    pcall(logger.log, logger, "debug", "sql.query", fields)
    if slow then pcall(logger.log, logger, "warning", "sql.slow_query", fields) end
  end
  if self._on_query then pcall(self._on_query, event) end
  if not ok then error(failure, 0) end
  return table.unpack(packed, 2, packed.n)
end

--- The instrumentation of the connections of a driver, from their options: `given` when there is one, none when it is
--- `false`, else one that logs through `logger`, or through `log.default()` as it is at each statement, with the
--- slow-query warning of one second.
---
--- Raises `hecate.core.ArgumentError` when `given` is neither an `Instrumentation`, `false` nor `nil`.
--- Complexity: time O(1), space O(1)
---@param given? hecate.sql.Instrumentation|false
---@param logger? hecate.log.Logger
---@return hecate.sql.Instrumentation|nil
function Instrumentation.of_connection(given, logger)
  if given == false then return nil end
  if given == nil then return Instrumentation({ logger = logger or log.default }) end
  if not core.is_instance_of(given, Instrumentation) then
    error(core.ArgumentError("sql.Instrumentation: the option `instrumentation` is an Instrumentation or false"), 0)
  end
  return given
end

--- A copy of the counters: `count`, `errors`, `slow`, `total_seconds`, `max_seconds`.
--- Complexity: time O(1), space O(1)
---@return table
function Instrumentation:stats()
  local copy = {}
  for key, value in pairs(self._stats) do copy[key] = value end
  return copy
end

return core.finalise(Instrumentation)
