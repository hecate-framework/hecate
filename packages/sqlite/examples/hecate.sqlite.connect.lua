-- Open an in-memory database, create a table, insert with named
-- parameters and read the rows back.
local sqlite = require("hecate.sqlite")

local connection <close> = sqlite.connect("sqlite://:memory:")
connection:execute("CREATE TABLE books (id INTEGER PRIMARY KEY, title TEXT NOT NULL)")
connection:execute("INSERT INTO books (title) VALUES (:title)", { title = "Dune" })
local result = connection:query("SELECT id, title FROM books")
for row in result:rows() do
  print(row.id, row.title)
end
-- Prints: 1	Dune
