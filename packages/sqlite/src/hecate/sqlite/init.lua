-- hecate.sqlite: the SQLite driver of hecate.sql over the C binding `hecate.sqlite.native`.
--
-- This is the synchronous layer: a call blocks the calling thread for its duration. The execution on the libuv thread
-- pool is a later step and waits for the answer to OQ-182 (point 3); the public API will not change.
global <const> require, type, error, pcall, tostring, tonumber, math, string, ipairs, select, table, pairs

local core = require("hecate.core")
local sql = require("hecate.sql")
local native = require("hecate.sqlite.native")
local transactions = require("hecate.sql.transaction")

local DatabaseError = sql.DatabaseError

--- The extended result codes (https://sqlite.org/rescode.html) that map to a SQLSTATE of the shared hierarchy.
local EXTENDED <const> = {
  [2067] = "23505", [1555] = "23505", -- UNIQUE, PRIMARYKEY
  [787] = "23503", -- FOREIGNKEY
  [1299] = "23502", -- NOTNULL
  [275] = "23514", -- CHECK
}

--- The SQLSTATE that stands for an SQLite result code, or nil when the code has no equivalent.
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

--- Raises the error of the shared hierarchy for a failed call of the binding. The message is the one of SQLite, which
--- holds no row value or parameter (OQ-111).
---@param message string
---@param code integer
local function raise(message, code)
  error(sql.error_from_sqlstate(sqlstate_of(code, message), { message = message, native_code = code }), 0)
end

local function check(value, message, code)
  if value == nil then raise(message, code) end
  return value
end

--- Whether the statement changes rows, from its first keyword (SQLite reports the previous count otherwise).
local function is_write(text)
  local upper = text:upper()
  local word = upper:match("^%s*(%a+)")
  if word == "WITH" then return upper:find("%f[%a](INSERT)%f[%A]") or upper:find("%f[%a]UPDATE%f[%A]")
      or upper:find("%f[%a]DELETE%f[%A]") or false end
  return word == "INSERT" or word == "UPDATE" or word == "DELETE" or word == "REPLACE"
end

--- Binds `parameters` (the list or table `order` selects) to a native statement.
local function bind_all(statement, order, parameters)
  local values = parameters or {}
  local count = #order
  if count == 0 then
    -- No uniform placeholder: the text already uses SQLite's own `?N` (what the translator of the dialect writes).
    count = #values
  else
    values = sql.bind(order, values)
  end
  for index = 1, count do
    local value = values[index]
    if value == sql.NULL then value = nil end
    local ok, bound, message, code = pcall(statement.bind, statement, index, value)
    if not ok then
      error(core.ArgumentError(("sqlite: parameter %s has a type SQLite cannot bind (expected nil, boolean, number or string)")
        :format(tostring(order[index] or index))), 0)
    end
    if not bound then raise(message, code) end
  end
end

--- Runs a prepared native statement to the end and builds the result.
local function run(db, statement, text, order, parameters, max_rows)
  statement:reset()
  statement:clear_bindings()
  bind_all(statement, order, parameters)
  local count = statement:column_count()
  local columns = {}
  for i = 1, count do columns[i] = { name = statement:column_name(i) } end
  local tuples, message, code = statement:tuples(sql.NULL, max_rows)
  if tuples == nil then
    statement:reset()
    raise(message, code)
  end
  statement:reset()
  local fields = { columns = columns, tuples = tuples }
  if count == 0 and is_write(text) then
    fields.affected = db:changes()
    if fields.affected > 0 then fields.last_insert_id = db:last_insert_rowid() end
  end
  return sql.ResultSet(fields)
end

--- A prepared statement of a connection, reusable until closed.
---@class hecate.sqlite.Statement : hecate.sql.Statement
local Statement = core.class("Statement", nil, { implements = { sql.Statement } })

---@param connection hecate.sqlite.Connection
---@param native_statement any
---@param text string
---@param order (integer|string)[]
function Statement:init(connection, native_statement, text, order)
  self._connection, self._statement, self._text, self._order = connection, native_statement, text, order
end

local function open_statement(self)
  if not self._statement then error(core.StateError("sqlite.Statement: the statement is closed"), 3) end
  return self._statement
end

--- Executes the statement with `parameters` (a list for `$n`, a table for `:name`).
---@param parameters? table
---@return hecate.sql.ResultSet
function Statement:execute(parameters)
  return run(self._connection._db, open_statement(self), self._text, self._order, parameters, self._connection._max_rows)
end

--- Same as `execute`; the name tells the intent.
---@param parameters? table
---@return hecate.sql.ResultSet
function Statement:query(parameters) return self:execute(parameters) end

--- Finalizes the statement; closing twice is allowed.
function Statement:close()
  if self._statement then
    self._statement:finalize()
    self._statement = nil
  end
end

function Statement:__close() self:close() end

--- One open database. Use it from one computation at a time inside a transaction.
---@class hecate.sqlite.Connection : hecate.sql.Connection
local Connection = core.class("Connection", nil, { implements = { sql.Connection } })

---@param driver hecate.sqlite.Driver
---@param db any  the native connection
---@param max_rows? integer
---@param cache_size? integer  statements kept prepared (default 100, 0: none)
function Connection:init(driver, db, max_rows, cache_size)
  self._driver, self._db, self._max_rows = driver, db, max_rows
  self._cache, self._queue, self._cache_size = {}, {}, cache_size or 100
end

local function open_db(self)
  if not self._db then error(core.StateError("sqlite.Connection: the connection is closed"), 3) end
  return self._db
end

--- The prepared statement of `text`, from the cache of the connection when it holds one (a statement is prepared once, its
--- placeholders translated once). The cache is bounded (`statement_cache_size`); the oldest entry is finalized beyond it.
local function cached(self, db, text)
  local entry = self._cache[text]
  if entry then return entry end
  local translated, order = sql.translate_placeholders(text, "question")
  local statement, message, code = db:prepare(translated)
  if not statement then raise(message, code) end
  entry = { statement = statement, text = translated, order = order }
  local size = self._cache_size
  if size > 0 then
    local queue = self._queue
    if #queue >= size then
      local oldest = table.remove(queue, 1)
      self._cache[oldest].statement:finalize()
      self._cache[oldest] = nil
    end
    queue[#queue + 1] = text
    self._cache[text] = entry
  end
  return entry
end

local function send(self, text, parameters)
  if sql.dialect.is_expression(text) then return sql.dialect.run(self, text, "execute") end
  local db = open_db(self)
  local entry = cached(self, db, text --[[@as string]])
  local ok, result = pcall(run, db, entry.statement, entry.text, entry.order, parameters, self._max_rows)
  if not ok then entry.statement:reset() end
  if self._cache[text] ~= entry then entry.statement:finalize() end
  if not ok then error(result, 0) end
  return result
end

--- Executes a statement (text with `$n` or `:name` placeholders, or an expression tree of `hecate.query`).
---@param text string|hecate.query.Node
---@param parameters? table
---@return hecate.sql.ResultSet
function Connection:execute(text, parameters) return send(self, text, parameters) end

--- Same as `execute`; the name tells the intent.
---@param text string|hecate.query.Node
---@param parameters? table
---@return hecate.sql.ResultSet
function Connection:query(text, parameters)
  if sql.dialect.is_expression(text) then return sql.dialect.run(self, text --[[@as hecate.query.Node]], "query") end
  return send(self, text, parameters)
end

--- Prepares a statement for repeated use.
---@param text string
---@return hecate.sqlite.Statement
function Connection:prepare(text)
  local db = open_db(self)
  local translated, order = sql.translate_placeholders(text, "question")
  local statement, message, code = db:prepare(translated)
  if not statement then raise(message, code) end
  return Statement(self, statement, translated, order)
end

--- Runs `fn(tx)` in a transaction (a savepoint when nested). SQLite is always serializable: `isolation = "serializable"`
--- is accepted, any other level raises `ArgumentError`, and so does `read_only` (open the database read-only instead).
---@param fn fun(tx: hecate.sql.TransactionHandle): any
---@param options? hecate.sql.TransactionOptions
---@return any
function Connection:transaction(fn, options)
  options = options or {}
  if options.isolation ~= nil and options.isolation ~= "serializable" then
    error(core.ArgumentError("sqlite.transaction: SQLite is serializable; isolation " .. tostring(options.isolation)
      .. " is not available"), 2)
  end
  if options.read_only then
    error(core.ArgumentError("sqlite.transaction: read_only is not available; open the database with readonly = true"), 2)
  end
  return sql.transaction(self, fn, {})
end

---@return table
function Connection:descriptor() return self._driver:descriptor() end

--- The pool calls it when the connection comes back: a transaction left open is rolled back.
function Connection:reset()
  if self._db and transactions.depth(self) > 0 then self:execute("ROLLBACK") end
end

--- Whether the connection answers.
---@return boolean
function Connection:ping()
  return self._db ~= nil and pcall(self.execute, self, "SELECT 1")
end

--- Closes the connection; closing twice is allowed.
function Connection:close()
  if self._db then
    for _, entry in pairs(self._cache) do entry.statement:finalize() end
    self._cache, self._queue = {}, {}
    self._db:close()
    self._db = nil
  end
end

function Connection:__close() self:close() end

--- The SQLite driver.
---@class hecate.sqlite.Driver : hecate.sql.Driver
---@overload fun(): hecate.sqlite.Driver
local Driver = core.class("Driver", nil, { implements = { sql.Driver } })

--- What `connect` accepts as a table (a URL `sqlite:///path/to.db` or `sqlite://:memory:` is accepted as well).
---@class hecate.sqlite.ConnectOptions
---@field path? string  file path or `:memory:` (default)
---@field readonly? boolean  open without write access, never create (default false)
---@field busy_timeout? integer  milliseconds to wait for a lock (default 5000)
---@field max_rows? integer  most rows one call may receive (default: unbounded); beyond it the call fails
---@field statement_cache_size? integer  statements kept prepared per connection (default 100, 0: none)
---@field foreign_keys? boolean  enforce foreign keys (default true; SQLite's own default is off)
---@field journal_mode? string  for a file database, e.g. `wal` (default `wal`; ignored for `:memory:`)

local JOURNAL_MODES <const> = { delete = true, truncate = true, persist = true, memory = true, wal = true, off = true }

---@param target string|hecate.sqlite.ConnectOptions
---@return hecate.sqlite.ConnectOptions
local function options_of(target)
  if type(target) == "string" then
    if target == ":memory:" then return { path = ":memory:" } end
    local url = sql.parse_url(target)
    if url.scheme ~= "sqlite" then
      error(core.ArgumentError("sqlite.connect: the URL scheme must be sqlite, not " .. url.scheme), 3)
    end
    local options = { path = url.database or ":memory:" }
    local o = url.options
    if o.readonly then options.readonly = o.readonly == "true" or o.readonly == "1" end
    if o.busy_timeout then options.busy_timeout = math.tointeger(tonumber(o.busy_timeout)) end
    if o.foreign_keys then options.foreign_keys = o.foreign_keys ~= "false" and o.foreign_keys ~= "0" end
    if o.statement_cache_size then options.statement_cache_size = math.tointeger(tonumber(o.statement_cache_size)) end
    if o.max_rows then options.max_rows = math.tointeger(tonumber(o.max_rows)) end
    options.journal_mode = o.journal_mode
    return options
  elseif type(target) == "table" then
    return target
  end
  error(core.ArgumentError("sqlite.connect: expected a URL or a table of options"), 3)
end

--- Opens a database.
---
--- Raises `hecate.sql.ConnectionError` when it cannot be opened.
---@param target string|hecate.sqlite.ConnectOptions
---@return hecate.sqlite.Connection
function Driver:connect(target)
  local options = options_of(target)
  local path = options.path or ":memory:"
  local flags = options.readonly and native.OPEN_READONLY or (native.OPEN_READWRITE | native.OPEN_CREATE)
  local db, message, code = native.open(path, flags | native.OPEN_URI)
  if not db then
    error(sql.ConnectionError({ message = message, context = { native_code = code, sqlstate = "08001" } }), 0)
  end
  local connection = Connection(self, db, options.max_rows, options.statement_cache_size)
  local ok, failure = pcall(function()
    check(db:busy_timeout(options.busy_timeout or 5000))
    if options.foreign_keys ~= false then check(db:exec("PRAGMA foreign_keys = ON")) end
    local mode = options.journal_mode or "wal"
    if not JOURNAL_MODES[mode:lower()] then
      error(core.ArgumentError("sqlite.connect: unknown journal_mode " .. mode), 0)
    end
    if path ~= ":memory:" and not options.readonly then check(db:exec("PRAGMA journal_mode = " .. mode:lower())) end
  end)
  if not ok then
    connection:close()
    error(failure, 0)
  end
  return connection
end

---@return { dialect: string, version: string, capabilities: table }
function Driver:descriptor()
  return { dialect = "sqlite", version = (native.version()), capabilities = { savepoints = true } }
end

return {
  version = "0.1.0",
  Driver = core.finalise(Driver), Connection = core.finalise(Connection), Statement = core.finalise(Statement),
  --- A driver ready to connect.
  ---@return hecate.sqlite.Driver
  driver = function() return Driver() end,
  --- Opens a connection with a new driver: `sqlite.connect("sqlite://:memory:")`.
  ---@param target string|hecate.sqlite.ConnectOptions
  ---@return hecate.sqlite.Connection
  connect = function(target) return Driver():connect(target) end,
}
