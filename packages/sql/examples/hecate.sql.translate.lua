-- One query tree, one text per dialect: names are quoted, values stay out
-- of the text as parameters, and what a server lacks is refused.
local query = require("hecate.query")
local sql = require("hecate.sql")

local books = query.relation("books", { attribute_names = { "id", "title" } })
local find = query.from(books):selection(books.title:equals("Dune")):projection(books.id)

local function translate(dialect, tree)
  return sql.dialect.translate({ dialect = dialect }, tree)[1]
end

print(translate("postgresql", find).text)
-- Prints: SELECT "books"."id" FROM "books" WHERE "books"."title" = $1
print(translate("mysql", find).text)
-- Prints: SELECT `books`.`id` FROM `books` WHERE `books`.`title` = ?
print(translate("sqlserver", find).text)
-- Prints: SELECT [books].[id] FROM [books] WHERE [books].[title] = @p1
print(translate("sqlite", find).parameters[1])
-- Prints: Dune

-- SQL Server writes RETURNING as OUTPUT; MySQL has no equivalent.
local add = query.insert(books, { "title" }):values({ "Dune" }):returning(books.id)
print(translate("sqlserver", add).text)
-- Prints: INSERT INTO [books] ([title]) OUTPUT INSERTED.[id] VALUES (@p1)

---@type boolean, any
local ok, err = pcall(translate, "mysql", add)
print(ok, err.context.reason)
-- Prints: false	unsupported_capability
