-- Encoders of the messages a *server* sends, for the tests of the driver (they play the server on a
-- `hecate.postgresql.scripted` stream). The driver itself never needs them.
global <const> require, type, string, table, ipairs

local pack = string.pack

--- Builders of backend messages, as bytes.
---@class hecate.postgresql.backend
local M = {}

---@param tag string
---@param body? string
---@return string
local function frame(tag, body)
  body = body or ""
  return pack(">c1I4", tag, #body + 4) .. body
end
--- A message of any type byte and body.
M.message = frame

---@param code integer
---@param rest? string
local function auth(code, rest) return frame("R", pack(">I4", code) .. (rest or "")) end

--- The `auth ok` message.
---@return string
function M.auth_ok() return auth(0) end
--- The `auth cleartext` message.
---@return string
function M.auth_cleartext() return auth(3) end
---@param salt string
---@return string
function M.auth_md5(salt) return auth(5, salt) end
--- The `auth gss` message.
---@return string
function M.auth_gss() return auth(7) end
---@param mechanisms string[]
---@return string
function M.auth_sasl(mechanisms) return auth(10, table.concat(mechanisms, "\0") .. "\0\0") end
---@param data string
---@return string
function M.auth_sasl_continue(data) return auth(11, data) end
---@param data string
---@return string
function M.auth_sasl_final(data) return auth(12, data) end
---@param name string
---@param value string
---@return string
function M.parameter_status(name, value) return frame("S", name .. "\0" .. value .. "\0") end
---@param pid integer
---@param secret string
---@return string
function M.backend_key_data(pid, secret) return frame("K", pack(">I4", pid) .. secret) end
---@param status? string  `I` (default), `T` or `E`
---@return string
function M.ready(status) return frame("Z", status or "I") end
---@param tag string
---@return string
function M.command_complete(tag) return frame("C", tag .. "\0") end
--- The `parse complete` message.
---@return string
function M.parse_complete() return frame("1") end
--- The `bind complete` message.
---@return string
function M.bind_complete() return frame("2") end
--- The `close complete` message.
---@return string
function M.close_complete() return frame("3") end
--- The `no data` message.
---@return string
function M.no_data() return frame("n") end
--- The `empty query` message.
---@return string
function M.empty_query() return frame("I") end
--- The `portal suspended` message.
---@return string
function M.portal_suspended() return frame("s") end
---@param oids integer[]
---@return string
function M.parameter_description(oids)
  local parts = { pack(">I2", #oids) }
  for _, oid in ipairs(oids) do parts[#parts + 1] = pack(">I4", oid) end
  return frame("t", table.concat(parts))
end

--- `RowDescription` from `{ name, type_oid, format?, modifier? }` entries.
---@param fields { [1]: string, [2]: integer, [3]?: integer, [4]?: integer }[]
---@return string
function M.row_description(fields)
  local parts = { pack(">I2", #fields) }
  for _, field in ipairs(fields) do
    parts[#parts + 1] = field[1] .. "\0" .. pack(">I4i2I4i2i4I2", 0, 0, field[2], -1, field[4] or -1, field[3] or 0)
  end
  return frame("T", table.concat(parts))
end

--- `DataRow`: strings, `false` for NULL.
---@param values (string|false)[]
---@return string
function M.data_row(values)
  local parts = { pack(">I2", #values) }
  for _, value in ipairs(values) do
    parts[#parts + 1] = value == false and pack(">i4", -1) or (pack(">I4", #value) .. value)
  end
  return frame("D", table.concat(parts))
end

local FIELD_CODES = {
  severity = "S", severity_nonlocalized = "V", sqlstate = "C", message = "M", detail = "D", hint = "H", position = "P",
  schema = "s", table = "t", column = "c", datatype = "d", constraint = "n", where = "W",
}
local FIELD_ORDER = { "severity", "severity_nonlocalized", "sqlstate", "message", "detail", "hint", "position", "schema",
  "table", "column", "datatype", "constraint", "where" }

local function fields_body(fields)
  local parts = {}
  for _, name in ipairs(FIELD_ORDER) do
    if fields[name] then parts[#parts + 1] = FIELD_CODES[name] .. fields[name] .. "\0" end
  end
  parts[#parts + 1] = "\0"
  return table.concat(parts)
end

--- `ErrorResponse` from named fields (`severity`, `sqlstate`, `message`, `detail`, ...).
---@param fields table<string, string>
---@return string
function M.error_response(fields)
  fields.severity = fields.severity or "ERROR"
  return frame("E", fields_body(fields))
end
---@param fields table<string, string>
---@return string
function M.notice(fields)
  fields.severity = fields.severity or "NOTICE"
  return frame("N", fields_body(fields))
end
---@param pid integer
---@param channel string
---@param payload string
---@return string
function M.notification(pid, channel, payload) return frame("A", pack(">I4", pid) .. channel .. "\0" .. payload .. "\0") end

local function copy_response(tag)
  return function(format, columns)
    local parts = { pack(">I1I2", format, columns) }
    for _ = 1, columns do parts[#parts + 1] = pack(">I2", format) end
    return frame(tag, table.concat(parts))
  end
end
M.copy_in_response = copy_response("G")
M.copy_out_response = copy_response("H")
---@param data string
---@return string
function M.copy_data(data) return frame("d", data) end
--- The `copy done` message.
---@return string
function M.copy_done() return frame("c") end

--- A responder for `ScriptedStream` that plays a trivial server: it accepts any startup (trust login, UTF8), answers
--- every `Query` with a `CommandComplete` named after its first word (an empty query with `EmptyQueryResponse`), tracks
--- `BEGIN`/`COMMIT`/`ROLLBACK` in the status of `ReadyForQuery`, and answers an extended batch (`Parse`, `Describe`, `Bind`,
--- `Execute`, `Close`, `Sync`) with the matching completions and no rows. For the conformance suite.
---@return fun(data: string): string|nil responder
function M.trivial_server()
  local status = "I"
  return function(data)
    if #data >= 8 and string.unpack(">I4", data, 5) == 196608 then
      return M.auth_ok() .. M.parameter_status("server_version", "16.0") .. M.parameter_status("client_encoding", "UTF8")
        .. M.backend_key_data(1, "\1\2\3\4") .. M.ready("I")
    end
    local out, pos = {}, 1
    while pos <= #data do
      local tag, length = string.unpack(">c1I4", data, pos)
      local body = data:sub(pos + 5, pos + length)
      pos = pos + 1 + length
      if tag == "Q" then
        local sql = body:sub(1, -2)
        local word = sql:match("^%s*(%a*)"):upper()
        if word == "" then out[#out + 1] = M.empty_query()
        else
          if word == "BEGIN" then status = "T" elseif word == "COMMIT" or word == "ROLLBACK" then status = "I" end
          out[#out + 1] = M.command_complete(word)
        end
        out[#out + 1] = M.ready(status)
      elseif tag == "P" then out[#out + 1] = M.parse_complete()
      elseif tag == "D" then out[#out + 1] = M.parameter_description({}) .. M.no_data()
      elseif tag == "B" then out[#out + 1] = M.bind_complete()
      elseif tag == "E" then out[#out + 1] = M.command_complete("SELECT 0")
      elseif tag == "C" then out[#out + 1] = M.close_complete()
      elseif tag == "S" then out[#out + 1] = M.ready(status)
      end
    end
    return table.concat(out)
  end
end

return M
