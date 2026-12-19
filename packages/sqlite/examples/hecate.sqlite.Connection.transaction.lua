-- A transaction commits when the function returns and rolls back
-- when it raises; a unique violation is an IntegrityViolationError.
local core = require("hecate.core")
local sql = require("hecate.sql")
local sqlite = require("hecate.sqlite")

local connection <close> = sqlite.connect("sqlite://:memory:")
connection:execute("CREATE TABLE books (isbn TEXT PRIMARY KEY)")
connection:transaction(function()
  connection:execute("INSERT INTO books VALUES ($1)", { "978-0" })
end)
local ok, err = pcall(connection.execute, connection, "INSERT INTO books VALUES ($1)", { "978-0" })
---@cast err any
print(ok, core.is_instance_of(err, sql.IntegrityViolationError), err.context.kind)
-- Prints: false	true	unique
