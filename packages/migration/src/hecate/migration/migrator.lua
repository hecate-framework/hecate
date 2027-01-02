-- The runner: sequences the migrations and records them in a dedicated relation (data-access.md, "hecate.migration").
global <const> require, type, error, pcall, ipairs, table, os, tostring, string, math

local core = require("hecate.core")
local query = require("hecate.query")
local log = require("hecate.log")
local errors = require("hecate.migration.errors")
local Migration = require("hecate.migration.migration").Migration

local MigrationError = errors.MigrationError

--- What a migration receives: the connection of the run and the statements it may send. A migration expresses its
--- changes with the database-schema definition API of `hecate.query`, or raw SQL text.
---@class hecate.migration.Context
---@field dialect string  the dialect the driver reports
---@field connection table
---@overload fun(connection: table): hecate.migration.Context
local Context = core.class("Context")

--- Complexity: time O(1), space O(1)
---@param connection table
function Context:init(connection)
  self.connection = connection
  self.statements = {} -- the text of each statement sent, in order (reported when a run without transaction fails)
  self.dialect = connection:descriptor().dialect
end

--- Sends a statement (text with its bound parameters, or an expression tree of `hecate.query`).
--- Complexity: time O(1) amortised, space O(n)
--- n number of tuples of the result
---@param statement string|hecate.query.Node
---@param parameters? any[]
---@return hecate.sql.ResultSet
function Context:execute(statement, parameters)
  local result = self.connection:execute(statement, parameters)
  self.statements[#self.statements + 1] = type(statement) == "string" and statement or "<expression>"
  return result
end

--- Runs a query and returns its result set.
--- Complexity: time O(1), space O(n)
--- n number of tuples of the result
---@param statement string|hecate.query.Node
---@param parameters? any[]
---@return hecate.sql.ResultSet
function Context:query(statement, parameters) return self.connection:query(statement, parameters) end

--- One line of `Migrator:status`.
---@class hecate.migration.Status
---@field id string
---@field name string
---@field state "applied"|"pending"|"changed"|"missing"  `changed`: applied, but the source no longer matches the recorded checksum; `missing`: applied, but no migration of that identifier is known
---@field applied_at? string  UTC, when applied

--- Options of `Migrator`.
---@class hecate.migration.MigratorOptions
---@field connection table  a `hecate.sql` connection
---@field migrations hecate.migration.Migration[]
---@field table_name? string  the applied-migration relation (default `hecate_migrations`)
---@field transactional_ddl? boolean  overrides what the descriptor of the connection says (without it: PostgreSQL, SQLite and SQL Server yes; MySQL and MariaDB no, they commit implicitly on DDL)
---@field logger? hecate.log.Logger  receives the warning for a pending migration older than the latest applied one (default: `log.default()`)
---@field now? fun(): string  the clock, UTC, `YYYY-MM-DD hh:mm:ss` (tests); stored in a `timestamp` attribute (no zone)

--- Whether identifier `a` is before `b`: digit strings compared as numbers, whatever their leading zeros.
local function before(a, b)
  local x, y = a:match("^0*(.*)$"), b:match("^0*(.*)$")
  if #x ~= #y then return #x < #y end
  if x ~= y then return x < y end
  return a < b
end

local function by_identifier(a, b) return before(a.id, b.id) end

--- Applies and rolls back migrations, and reports where the database stands.
---@class hecate.migration.Migrator
---@overload fun(options: hecate.migration.MigratorOptions): hecate.migration.Migrator
local Migrator = core.class("Migrator")

local TRANSACTIONAL = { postgresql = true, sqlite = true, sqlserver = true }

--- `<id> (<name>)`, or the identifier alone for a migration without a name.
local function label(id, name)
  if name == nil or name == "" then return id end
  return id .. " (" .. name .. ")"
end

local function refuse(reason, message, context)
  context = context or {}
  context.reason = reason
  error(MigrationError("migration: " .. message, { context = context }), 3)
end

--- Complexity: time O(m log m), space O(m)
--- m number of migrations
---@param options hecate.migration.MigratorOptions
function Migrator:init(options)
  if type(options) ~= "table" or type(options.connection) ~= "table" then
    error(core.ArgumentError("migration.Migrator: options.connection is required"), 3)
  end
  local ordered, seen = {}, {}
  for _, migration in ipairs(options.migrations or {}) do
    if not core.is_instance_of(migration, Migration) then
      refuse("invalid_migration", "every migration must be a hecate.migration.Migration")
    end
    if seen[migration.id] then refuse("duplicate_id", "two migrations share the identifier " .. migration.id, { id = migration.id }) end
    seen[migration.id] = migration
    ordered[#ordered + 1] = migration
  end
  table.sort(ordered, by_identifier)
  self._connection, self._migrations, self._by_id = options.connection, ordered, seen
  self._logger = options.logger
  local name = options.table_name or "hecate_migrations"
  self._relation = query.relation(name, { attribute_names = { "id", "name", "checksum", "applied_at" } })
  self._now = options.now or function() return tostring(os.date("!%Y-%m-%d %H:%M:%S")) end
  local descriptor = options.connection:descriptor()
  -- The descriptor says whether the dialect has transactional DDL; a driver that does not report it is judged by name.
  local reported = descriptor.capabilities and descriptor.capabilities.transactional_ddl
  if options.transactional_ddl ~= nil then self._transactional = options.transactional_ddl == true
  elseif reported ~= nil then self._transactional = reported == true
  else self._transactional = TRANSACTIONAL[descriptor.dialect] == true end
end

function Migrator:_ensure_relation()
  local relation = self._relation
  local ok = pcall(function() return self._connection:query(query.from(relation):projection(relation.id):limit(1)) end)
  if ok then return end
  local definition = query.definition
  local types = definition.types
  self._connection:execute(definition.create_relation(relation,
    definition.attribute_definition("id", types.varchar(32), { not_null = true }),
    definition.attribute_definition("name", types.varchar(255), { not_null = true }),
    definition.attribute_definition("checksum", types.varchar(64), { not_null = true }),
    definition.attribute_definition("applied_at", types.timestamp, { not_null = true }),
    definition.primary_key({ "id" })))
end

---@return { id: string, name: string, checksum: string, applied_at: string }[]
function Migrator:_applied()
  self:_ensure_relation()
  local relation = self._relation
  local result = self._connection:query(query.from(relation):projection(relation.id, relation.name, relation.checksum,
    relation.applied_at):ordering(relation.id:ascending()))
  local rows = {}
  for row in result:rows() do rows[#rows + 1] = { id = row[1], name = row[2], checksum = row[3], applied_at = row[4] ~= nil and tostring(row[4]) or nil } end
  table.sort(rows, by_identifier)
  return rows
end

--- Where every migration stands: the known and the applied ones, ordered by identifier.
--- Complexity: time O(n log n), space O(n)
--- n number of migrations and of records of the applied-migration relation
---@return hecate.migration.Status[]
function Migrator:status()
  local applied, report, by_id = self:_applied(), {}, {}
  for _, row in ipairs(applied) do by_id[row.id] = row end
  for _, migration in ipairs(self._migrations) do
    local row = by_id[migration.id]
    local state = "pending"
    if row then state = row.checksum == migration.checksum and "applied" or "changed" end
    report[#report + 1] = { id = migration.id, name = migration.name, state = state, applied_at = row and row.applied_at }
  end
  for _, row in ipairs(applied) do
    if not self._by_id[row.id] then
      report[#report + 1] = { id = row.id, name = row.name, state = "missing", applied_at = row.applied_at }
    end
  end
  table.sort(report, by_identifier)
  return report
end

function Migrator:_check_consistent(report)
  local latest
  for _, line in ipairs(report) do
    if line.state == "changed" then
      refuse("checksum_mismatch", "migration " .. label(line.id, line.name) .. " was edited after it was applied",
        { id = line.id, name = line.name })
    elseif line.state == "missing" then
      refuse("missing_migration", "migration " .. label(line.id, line.name) .. " is applied but its file is gone",
        { id = line.id, name = line.name })
    end
    if line.state == "applied" then latest = line.id end
  end
  return latest
end

-- A pending migration older than the latest applied one (two developers added migrations in parallel) is applied, in
-- order, with a warning: it is not an error, the database is not left behind (the rule of Doctrine Migrations).
function Migrator:_warn_out_of_order(line, latest)
  local logger = self._logger or log.default()
  pcall(logger.log, logger, "warning",
    "migration " .. label(line.id, line.name) .. " is older than the latest applied migration " .. latest .. "; applied anyway",
    { id = line.id, name = line.name, latest_applied = latest })
end

function Migrator:_run(migration, direction)
  local connection, relation = self._connection, self._relation
  local context = Context(connection)
  local function body()
    migration[direction](migration, context)
    if direction == "up" then
      local applied_at = tostring(self._now())
      connection:execute(query.insert(relation, { "id", "name", "checksum", "applied_at" })
        :values({ migration.id, migration.name, migration.checksum, applied_at }))
    else
      connection:execute(query.delete(relation):where(relation.id:equals(migration.id)))
    end
  end
  local ok, failure
  if self._transactional then ok, failure = pcall(connection.transaction, connection, body)
  else ok, failure = pcall(body) end
  if not ok then
    local details = { reason = "failed", id = migration.id, name = migration.name, direction = direction }
    -- Without transactional DDL, what ran before the failure stays in the database and the migration is not
    -- recorded: say which statements were applied.
    if not self._transactional then details.applied_statements = context.statements end
    error(MigrationError("migration: " .. label(migration.id, migration.name) .. " failed on " .. direction,
      { context = details, cause = failure }), 0)
  end
end

--- Applies the pending migrations in order (with `to`, none after that identifier), each in its own transaction when the dialect has transactional DDL, and
--- records each one. Stops at the first failure (`MigrationError`, `reason = "failed"`). Refuses to run when an applied
--- migration was edited (`checksum_mismatch`) or is gone (`missing_migration`). A pending migration older than the latest applied one is applied with a warning (logger).
--- Complexity: time O(n log n), space O(n)
--- n number of migrations and of records of the applied-migration relation
---@param options? { to?: string }  apply nothing after the migration `to`
---@return string[] applied  the identifiers applied
function Migrator:apply(options)
  options = options or {}
  local report = self:status()
  local latest = self:_check_consistent(report)
  if options.to and not self._by_id[options.to] then
    refuse("unknown_target", "no migration " .. tostring(options.to), { id = options.to })
  end
  local applied = {}
  for _, line in ipairs(report) do
    if line.state == "pending" then
      if options.to and before(options.to, line.id) then break end
      if latest and before(line.id, latest) then
        self:_warn_out_of_order(line, latest)
      end
      self:_run(self._by_id[line.id], "up")
      applied[#applied + 1] = line.id
    end
  end
  return applied
end

--- Rolls back the latest applied migrations, newest first, with their `down`. A migration without `down` is
--- `irreversible` and nothing after it is touched.
--- Complexity: time O(n log n), space O(n)
--- n number of migrations and of records of the applied-migration relation
---@param options? { steps?: integer }  how many (default 1)
---@return string[] rolled_back
function Migrator:rollback(options)
  local steps = options and options.steps or 1
  if math.type(steps) ~= "integer" or steps < 1 then
    error(core.ArgumentError("migration.Migrator:rollback: steps must be a positive integer"), 2)
  end
  local report = self:status()
  self:_check_consistent(report)
  local chosen = {}
  for i = #report, 1, -1 do
    if report[i].state == "applied" and #chosen < steps then chosen[#chosen + 1] = self._by_id[report[i].id] end
  end
  for _, migration in ipairs(chosen) do
    if not migration:is_reversible() then
      refuse("irreversible", "migration " .. label(migration.id, migration.name) .. " has no down",
        { id = migration.id, name = migration.name })
    end
  end
  local done = {}
  for _, migration in ipairs(chosen) do
    self:_run(migration, "down")
    done[#done + 1] = migration.id
  end
  return done
end

return { Migrator = core.finalise(Migrator), Context = core.finalise(Context) }
