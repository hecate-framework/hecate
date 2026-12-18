-- Connect, bind parameters and read the result. `HECATE_POSTGRESQL_URL`
-- names the server (default postgresql://postgres@127.0.0.1:5432/postgres);
-- the parameters travel apart from the text.
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")

reactor.run(function()
  local url = os.getenv("HECATE_POSTGRESQL_URL") or "postgresql://postgres@127.0.0.1:5432/postgres"
  local connection <close> = postgresql.connect(url)
  local result = connection:query("SELECT $1::int4 + $2::int4 AS total, $3::text AS name", { 40, 2, "Ada" })
  local row = assert(result:first())
  print(row.total, row.name)
  -- Prints: 42	Ada
  print(result:columns()[1].type)
  -- Prints: integer
end)
