-- hecate.log: structured logging with RFC 5424 severities, per-scope context and pluggable sinks.
global <const> require, type, error, io, ipairs

local core = require("hecate.core")
local severities = require("hecate.log.internal.severity")
local ambient = require("hecate.log.internal.ambient")

--- Structured logging: severities, records, loggers and sinks.
---@class hecate.log
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field Severity hecate.log.Severity  the eight severities of RFC 5424, section 6.2.1
---@field Record hecate.log.Record  the class of log records
---@field Logger hecate.log.Logger  the class of loggers
---@field Secret hecate.log.Secret  marks a value that no sink renders
---@field MemorySink hecate.log.MemorySink  synchronous in-memory sink
---@field JsonLinesSink hecate.log.JsonLinesSink  sink writing one JSON object per line
---@field ConsoleSink hecate.log.ConsoleSink  sink writing human-readable lines
---@field FileSink hecate.log.FileSink  sink appending JSON lines to a file
---@field LimitedSink hecate.log.LimitedSink  decorator sink that samples and rate-limits records
---@field AsyncSink hecate.log.AsyncSink  decorator sink that writes from a detached computation, never suspending the caller
---@field DEFAULT_REDACT string[]  list of the field names the default logger redacts (do not modify it: copy it to extend it)
local log = {}
log.version = "0.2.0rc1"

log.Severity = require("hecate.log.severity")
log.Record = require("hecate.log.record")
log.Logger = require("hecate.log.logger")
log.Secret = require("hecate.log.secret")
log.MemorySink = require("hecate.log.memory_sink")
log.JsonLinesSink = require("hecate.log.json_lines_sink")
log.ConsoleSink = require("hecate.log.console_sink")
log.FileSink = require("hecate.log.file_sink")
log.LimitedSink = require("hecate.log.limited_sink")
log.AsyncSink = require("hecate.log.async_sink")

--- Runs `fn(...)` with `fields` added to the ambient context of every record logged by the running
--- computation and by the computations it forks or detaches meanwhile (ADR 0025). A logger without a
--- `context_provider` reads it; `fields` wins over the fields bound outside, and the context of a
--- logger wins over both.
---
--- Raises `hecate.core.ArgumentError` if `fields` is not a table, and
--- `hecate.core.NonYieldableContextError` outside a managed coroutine.
---@param fields table  the fields to bind, for example `{ request_id = "r1" }`
---@param fn fun(...): ...  the function run with the binding
---@param ... any  the arguments passed to `fn`
---@return any ...  the results of `fn`
function log.bind(fields, fn, ...)
  if type(fields) ~= "table" then
    error(core.ArgumentError(("log.bind: expects a table of fields, got %s"):format(type(fields))), 2)
  end
  return ambient.bind(fields, fn, ...)
end

--- The field names the default logger redacts: credentials, tokens, keys, session identifiers and the
--- HTTP headers that carry them. Matching is by exact field name, case-insensitive (the `redact` option of
--- `Logger`); it never covers free text in a message. Treat it as read-only (the default logger reads it each
--- time it is built): to extend it, copy it, `table.move(log.DEFAULT_REDACT, 1, #log.DEFAULT_REDACT, 1, names)`,
--- add names, and pass the result as the `redact` option of a `Logger`.
log.DEFAULT_REDACT = {
  "password", "passwd", "secret", "client_secret", "token", "access_token", "refresh_token", "id_token",
  "api_key", "apikey", "x-api-key", "private_key", "authorization", "proxy-authorization", "cookie",
  "set-cookie", "session", "sessionid", "csrf", "database_url", "dsn", "connection_string",
}

local default_logger = nil

--- Returns the process-wide default logger (OQ-79): created on first use, it writes human-readable lines
--- through a `ConsoleSink` to the standard error stream at severity `informational`, synchronously, and
--- redacts the field names of `log.DEFAULT_REDACT` (by exact name, never in free text). Packages
--- that have something to log and were given no `logger` use it, so none builds a parallel mechanism.
---@return hecate.log.Logger logger
function log.default()
  if default_logger == nil then
    default_logger = log.Logger({
      name = "hecate",
      redact = log.DEFAULT_REDACT,
      sinks = { log.ConsoleSink({ output = function(line) io.stderr:write(line) end }) },
    })
  end
  return default_logger
end

--- Replaces the default logger (the kernel does so with the logging keys of its configuration); `nil`
--- discards it, and the next `log.default()` builds the console one again.
---
--- Raises `hecate.core.ArgumentError` if `logger` is neither `nil` nor a `hecate.log.Logger`.
---@param logger hecate.log.Logger?
function log.set_default(logger)
  if logger ~= nil and not core.is_instance_of(logger, log.Logger) then
    error(core.ArgumentError("log.set_default: expects a Logger or nil"), 2)
  end
  default_logger = logger
end

--- Returns the numerical code of a severity, as in RFC 5424, section 6.2.1 (0 for `emergency` to 7 for `debug`).
---@param severity hecate.core.EnumerationValue  a `hecate.log.Severity` value
---@return integer code
function log.severity_code(severity) return severities.code(severity) end

return log
