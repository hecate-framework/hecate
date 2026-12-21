-- A transaction commits when the function returns and rolls back when it
-- raises; a unique violation is an IntegrityViolationError. Run it on a
-- server whose `HECATE_MYSQL_URL` user may create temporary tables.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local mysql = require("hecate.mysql")

reactor.run(function()
  local url = os.getenv("HECATE_MYSQL_URL") or "mysql://root@127.0.0.1:3306/mysql"
  local connection <close> = mysql.connect(url)
  connection:execute("CREATE TEMPORARY TABLE books (isbn VARCHAR(20) PRIMARY KEY)")
  connection:transaction(function()
    connection:execute("INSERT INTO books VALUES (?)", { "978-0" })
  end)
  local ok, err = pcall(connection.execute, connection, "INSERT INTO books VALUES (?)", { "978-0" })
  ---@cast err any
  print(ok, core.is_instance_of(err, sql.IntegrityViolationError), err.context.kind)
  -- Prints: false	true	unique
end)
