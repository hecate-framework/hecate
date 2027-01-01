-- Errors of hecate.sqlite: the extended result codes of SQLite (https://sqlite.org/rescode.html) mapped onto the shared
-- hierarchy of `hecate.sql` through a SQLSTATE (`sql.error_from_sqlstate`), as the other drivers do.
global <const> require, tostring

local core = require("hecate.core")
local sql = require("hecate.sql")

--- The longest text kept in a message.
local MAX_TEXT = 512

--- Text made safe to show: control characters are removed and the length is capped at `MAX_TEXT` bytes.
--- Complexity: time O(n), space O(n)
--- n length of the text
---@param text any
---@return string
local function clean(text)
  return (tostring(text):gsub("%c", ""):sub(1, MAX_TEXT))
end

--- The extended result codes that map to a SQLSTATE of the shared hierarchy.
local EXTENDED <const> = {
  [2067] = "23505", [1555] = "23505", -- UNIQUE, PRIMARYKEY
  [787] = "23503", -- FOREIGNKEY
  [1299] = "23502", -- NOTNULL
  [275] = "23514", -- CHECK
}

--- The SQLSTATE that stands for an SQLite result code, or nil when the code has no equivalent.
--- Complexity: time O(n), space O(1)
--- n length of the message
---@param code integer  an extended result code
---@param message string
---@return string|nil
local function sqlstate_of(code, message)
  if EXTENDED[code] then return EXTENDED[code] end
  local primary = code & 0xff
  if primary == 19 then return "23000" end -- other constraint
  if primary == 5 or primary == 6 then return "40001" end -- BUSY, LOCKED: retry the transaction
  if primary == 14 or primary == 26 or primary == 23 then return "08001" end -- CANTOPEN, NOTADB, AUTH
  if primary == 1 and (message:find("syntax error", 1, true) or message:find("no such ", 1, true)
      or message:find("already exists", 1, true)) then
    return "42000"
  end
  return nil
end

--- The error of a failure as the native module reports it (`native/README.md`). The message is the one of SQLite, which
--- names objects; it may quote a fragment of the statement, or a parameter SQLite could not use (OQ-111).
--- Complexity: time O(n), space O(n)
--- n length of the message
---@param failure { kind: string, message?: string, reason?: string, number?: integer }
---@return hecate.core.Error
local function of(failure)
  local kind, number = failure.kind, failure.number
  local message = "sqlite: " .. clean(failure.message or "the operation failed")
  if kind == "argument" then
    return core.ArgumentError({ message = message })
  elseif kind == "connect" then
    local context = { reason = failure.reason, native_code = number, sqlstate = "08001" }
    return sql.ConnectionError({ message = message, context = context })
  elseif kind == "closed" then
    return sql.ConnectionError({ message = message, context = { reason = "closed" } })
  elseif kind == "limit" then
    return sql.error_from_sqlstate(nil, { message = message, context = { reason = failure.reason } })
  end
  local sqlstate = number and sqlstate_of(number, failure.message or "") or nil
  return sql.error_from_sqlstate(sqlstate, { message = message, native_code = number })
end

--- Whether the connection cannot be used after `failure`: the worker ended.
--- Complexity: time O(1), space O(1)
---@param failure { kind: string }
---@return boolean
local function fatal(failure)
  return failure.kind == "closed" or failure.kind == "connect"
end

return { clean = clean, sqlstate_of = sqlstate_of, of = of, fatal = fatal }
