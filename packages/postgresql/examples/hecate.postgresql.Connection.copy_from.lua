-- Load rows with `COPY ... FROM STDIN` and read them back with
-- `COPY ... TO STDOUT`. A chunk may split a row anywhere.
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")

reactor.run(function()
  local url = os.getenv("HECATE_POSTGRESQL_URL") or "postgresql://postgres@127.0.0.1:5432/postgres"
  local connection <close> = postgresql.connect(url)
  connection:execute("CREATE TEMP TABLE books (id int, title text)")
  print(connection:copy_from("COPY books FROM STDIN", { "1\tDune\n2\tEmma", "\n3\tUlysses\n" }))
  -- Prints: 3
  local rows, chunks = connection:copy_to("COPY (SELECT * FROM books ORDER BY id) TO STDOUT")
  print(rows, (assert(chunks)[2]:gsub("\n", "")))
  -- Prints: 3	2	Emma
end)
