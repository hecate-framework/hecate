-- A transaction commits when the function returns and rolls back when it fails; a nested one is a savepoint.
-- The fake driver stands in for a real one (`hecate.postgresql`, `hecate.sqlite`, ...): it records what it is sent.
local sql = require("hecate.sql")

local connection = sql.FakeDriver():connect("fake://")

sql.transaction(connection, function(tx)
  connection:execute("INSERT INTO books (title) VALUES ($1)", { "Dune" })
  local ok = pcall(sql.transaction, connection, function()
    connection:execute("INSERT INTO books (title) VALUES ($1)", { "Dune" })
    error("duplicate title", 0)
  end)
  print(ok)
  -- Prints: false
end)

local sent = {}
for _, statement in ipairs(connection.statements) do sent[#sent + 1] = statement.text end
print(table.concat(sent, "; "))
-- Prints: BEGIN; INSERT INTO books (title) VALUES ($1); SAVEPOINT hecate_sp_2; INSERT INTO books (title) VALUES ($1); ROLLBACK TO SAVEPOINT hecate_sp_2; RELEASE SAVEPOINT hecate_sp_2; COMMIT
