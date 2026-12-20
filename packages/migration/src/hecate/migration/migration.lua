-- A migration: an identifier sortable by time, a name, the checksum of its source, and the functions `up` and `down`.
global <const> require, type, error, pcall, load, tostring, string, setmetatable

local core = require("hecate.core")
local errors = require("hecate.migration.errors")
local sha256 = require("hecate.migration.sha256").sha256

local MigrationError = errors.MigrationError

--- One migration. `up` (and `down` when it is reversible) receive a `hecate.migration.Context`.
---@class hecate.migration.Migration
---@field id string  digits, sortable by time (`20261220175800`)
---@field name string  lowercase words joined by `_`
---@field checksum string  SHA-256 of the source text, as hexadecimal
---@field up fun(context: hecate.migration.Context)
---@field down? fun(context: hecate.migration.Context)
---@overload fun(fields: { id: string, name: string, source: string, up: function, down?: function }): hecate.migration.Migration
local Migration = core.class("Migration")

local function refuse(reason, message, context)
  context = context or {}
  context.reason = reason
  error(MigrationError("migration: " .. message, { context = context }), 3)
end

--- Creates a migration. `source` is the text the checksum is computed over (the file); a migration built in code gives
--- any text that changes when the migration does.
---@param fields { id: string, name: string, source: string, up: function, down?: function }
function Migration:init(fields)
  if type(fields) ~= "table" then refuse("invalid_migration", "fields must be a table") end
  if type(fields.id) ~= "string" or not fields.id:find("^%d+$") then
    refuse("invalid_migration", "the identifier must be digits, sortable by time", { id = tostring(fields.id) })
  end
  if type(fields.name) ~= "string" or not fields.name:find("^[a-z][a-z0-9_]*$") then
    refuse("invalid_migration", "the name must be lowercase words joined by '_'", { id = fields.id })
  end
  if type(fields.source) ~= "string" then refuse("invalid_migration", "source must be a string", { id = fields.id }) end
  if type(fields.up) ~= "function" then refuse("invalid_migration", "up must be a function", { id = fields.id }) end
  if fields.down ~= nil and type(fields.down) ~= "function" then
    refuse("invalid_migration", "down must be a function", { id = fields.id })
  end
  self.id, self.name, self.up, self.down = fields.id, fields.name, fields.up, fields.down
  self.checksum = sha256(fields.source)
end

--- Reads a migration from the text of its file `<id>_<name>.lua`. The file returns `{ up = function(context) ... end,
--- down = function(context) ... end }`; `down` is optional (without it the migration cannot be rolled back).
---@param file_name string  the base name, `20261220175800_create_users.lua`
---@param source string
---@return hecate.migration.Migration
local function from_source(file_name, source)
  if type(file_name) ~= "string" then refuse("invalid_file_name", "file_name must be a string") end
  local id, name = file_name:match("^(%d+)_([a-z][a-z0-9_]*)%.lua$")
  if not id then
    refuse("invalid_file_name", "'" .. file_name .. "' is not '<digits>_<name>.lua'", { file_name = file_name })
  end
  local chunk, why = load(source, "@" .. file_name, "t")
  if not chunk then refuse("invalid_source", tostring(why), { id = id, name = name }) end
  local ok, spec = pcall(chunk --[[@as function]])
  if not ok then refuse("invalid_source", "the file raised: " .. tostring(spec), { id = id, name = name }) end
  if type(spec) ~= "table" then refuse("invalid_source", "the file must return a table", { id = id, name = name }) end
  return Migration({ id = id, name = name, source = source, up = spec.up --[[@as function]], down = spec.down --[[@as function]] })
end

return { Migration = core.finalise(Migration), from_source = from_source }
