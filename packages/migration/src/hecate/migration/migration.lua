-- A migration: a class that extends `Migration` and defines `up` (and `down` when it is reversible).
global <const> require, type, error, pcall, load, tostring, string, setmetatable

local core = require("hecate.core")
local errors = require("hecate.migration.errors")
local sha256 = require("hecate.migration.sha256").sha256

local MigrationError = errors.MigrationError

-- Lua reads every line ending as a newline, so a checkout that converts them (Windows) holds the same migration.
local function checksum(source) return sha256((source:gsub("\r\n", "\n"))) end

--- The base class of every migration. A migration is a class that extends it and overrides `up` (the change), and `down`
--- when the change can be undone; both receive a `hecate.migration.Context`. The loader (`from_source`, or the command line)
--- instantiates the class with the identifier and the name of its file and the checksum of its text.
---
--- ```lua
--- local CreateBooks = core.class("CreateBooks", migration.Migration)
--- function CreateBooks:up(context) context:execute("CREATE TABLE books (id INTEGER)") end
--- function CreateBooks:down(context) context:execute("DROP TABLE books") end
--- return core.finalise(CreateBooks)
--- ```
---@class hecate.migration.Migration
---@field id string  digits, sortable by time (`20261220175800`)
---@field name string  lowercase words joined by `_`, or `""` for a migration whose file has no name
---@field checksum string  SHA-256 of the source text, as hexadecimal
---@overload fun(fields: { id: string, name: string, source: string }): hecate.migration.Migration
local Migration = core.class("Migration")

local function refuse(reason, message, context)
  context = context or {}
  context.reason = reason
  error(MigrationError("migration: " .. message, { context = context }), 3)
end

--- Creates a migration from the identifier, the name and the source text (the text the checksum is computed over, line endings
--- read as `\n`: the file; a migration built in code gives any text that changes when the migration does). Raises `MigrationError`
--- (`invalid_migration`) for an invalid identifier or name, and for a class that does not override `up`.
--- Complexity: time O(n), space O(n)
--- n bytes of the source
---@param fields { id: string, name: string, source: string }
function Migration:init(fields)
  if type(fields) ~= "table" then refuse("invalid_migration", "fields must be a table") end
  if type(fields.id) ~= "string" or not fields.id:find("^%d+$") then
    refuse("invalid_migration", "the identifier must be digits, sortable by time", { id = tostring(fields.id) })
  end
  if type(fields.name) ~= "string" or (fields.name ~= "" and not fields.name:find("^[a-z][a-z0-9_]*$")) then
    refuse("invalid_migration", "the name must be empty or lowercase words joined by '_'", { id = fields.id })
  end
  if type(fields.source) ~= "string" then refuse("invalid_migration", "source must be a string", { id = fields.id }) end
  if self.up == Migration.up then
    refuse("invalid_migration", "the class must override up", { id = fields.id, name = fields.name })
  end
  self.id, self.name = fields.id, fields.name
  self.checksum = checksum(fields.source)
end

--- The change. Overridden by every migration.
--- Complexity: time O(1), space O(1)
---@param context hecate.migration.Context
function Migration:up(context) refuse("invalid_migration", "the class must override up") end

--- The inverse of `up`. A migration that can be undone overrides it; by default it raises `MigrationError`
--- (`irreversible`).
--- Complexity: time O(1), space O(1)
---@param context hecate.migration.Context
function Migration:down(context)
  refuse("irreversible", "migration " .. tostring(self.id) .. (self.name ~= "" and (" (" .. tostring(self.name) .. ")") or "") .. " has no down",
    { id = self.id, name = self.name })
end

--- Whether the class overrides `down`.
--- Complexity: time O(1), space O(1)
---@return boolean
function Migration:is_reversible() return self.down ~= Migration.down end


local function extends_migration(class)
  local parent = core.superclass(class)
  while parent ~= nil do
    if parent == Migration then return true end
    parent = core.superclass(parent)
  end
  return false
end

--- Reads a migration from the text of its file `<id>_<name>.lua`, or `<id>.lua` (the name is optional, it is then empty). The file returns a class that extends
--- `hecate.migration.Migration`; it is instantiated with the identifier and the name of the file name and the checksum of
--- `source`, line endings read as `\n`.
--- Complexity: time O(n), space O(n)
--- n bytes of the source
---@param file_name string  the base name, `20261220175800_create_users.lua` or `20261220175800.lua`
---@param source string
---@return hecate.migration.Migration
local function from_source(file_name, source)
  if type(file_name) ~= "string" then refuse("invalid_file_name", "file_name must be a string") end
  local id, name = file_name:match("^(%d+)_([a-z][a-z0-9_]*)%.lua$")
  if not id then
    id, name = file_name:match("^(%d+)%.lua$"), ""
  end
  if not id then
    refuse("invalid_file_name", "'" .. file_name .. "' is not '<digits>_<name>.lua' or '<digits>.lua'", { file_name = file_name })
  end
  local chunk, why = load(source, "@" .. file_name, "t")
  if not chunk then refuse("invalid_source", tostring(why), { id = id, name = name }) end
  local ok, class = pcall(chunk --[[@as function]])
  if not ok then refuse("invalid_source", "the file raised: " .. tostring(class), { id = id, name = name }) end
  if not (core.is_class(class) and extends_migration(class)) then
    refuse("invalid_source", "the file must return a class that extends hecate.migration.Migration", { id = id, name = name })
  end
  return class({ id = id, name = name, source = source })
end

return { Migration = core.finalise(Migration), from_source = from_source }
