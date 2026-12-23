-- Connect, bind parameters and read the result. `HECATE_MYSQL_URL` names
-- the server (default mysql://root@127.0.0.1:3306/mysql); the parameters
-- travel apart from the text, in the binary protocol.
local reactor = require("hecate.reactor")
local mysql = require("hecate.mysql")

reactor.run(function()
  local url = os.getenv("HECATE_MYSQL_URL") or "mysql://root@127.0.0.1:3306/mysql"
  local connection <close> = mysql.connect(url)
  local result = connection:query("SELECT CAST(? AS SIGNED) + CAST(? AS SIGNED) AS total, ? AS name", { 40, 2, "Ada" })
  local row = assert(result:first())
  print(row.total, row.name)
  -- Prints: 42	Ada
end)
