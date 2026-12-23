-- A migration is a class that extends `Migration`; its file returns the
-- class. The checksum is the SHA-256 of the text, so an edited file is
-- detected once it was applied.
local migration = require("hecate.migration")

local file = migration.from_source("20261220000001_create_books.lua", [[
local core = require("hecate.core")
local migration = require("hecate.migration")

local CreateBooks = core.class("CreateBooks", migration.Migration)

function CreateBooks:up(context) context:execute("CREATE TABLE books (id INTEGER)") end
function CreateBooks:down(context) context:execute("DROP TABLE books") end

return core.finalise(CreateBooks)
]])
print(file.id, file.name)
-- Prints: 20261220000001	create_books
print(#file.checksum, file:is_reversible())
-- Prints: 64	true
