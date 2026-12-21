-- A migration file returns `up` and `down`; its checksum is the SHA-256
-- of the text, so an edited file is detected once it was applied.
local migration = require("hecate.migration")

local file = migration.from_source("20261220000001_create_books.lua", [[
return {
  up = function(context) context:execute("CREATE TABLE books (id INTEGER)") end,
  down = function(context) context:execute("DROP TABLE books") end,
}
]])
print(file.id, file.name)
-- Prints: 20261220000001	create_books
print(#file.checksum)
-- Prints: 64
