-- Open an in-memory database, create a table, insert with named
-- parameters and read the rows back. Opening suspends the computation,
-- not the reactor: the database lives on a thread of its own.
local reactor = require("hecate.reactor")
local sqlite = require("hecate.sqlite")

reactor.run(function()
  local connection <close> = sqlite.connect("sqlite://:memory:")
  connection:execute("CREATE TABLE books (id INTEGER PRIMARY KEY, title TEXT NOT NULL)")
  connection:execute("INSERT INTO books (title) VALUES (:title)", { title = "Dune" })
  local result = connection:query("SELECT id, title FROM books")
  for row in result:rows() do
    print(row.id, row.title)
  end
  -- Prints: 1	Dune
end)
