local core = require("hecate.core")
local query = require("hecate.query")
local migration = require("hecate.migration")

local definition = query.definition
local types = definition.types

local CreateBooks = core.class("CreateBooks", migration.Migration)

function CreateBooks:up(context)
  context:execute(definition.create_relation("books",
    definition.attribute_definition("id", types.integer,
      { identity = true, not_null = true }),
    definition.attribute_definition("title", types.varchar(120),
      { not_null = true }),
    definition.attribute_definition("isbn", types.varchar(13),
      { not_null = true }),
    definition.attribute_definition("published", types.integer,
      { not_null = true }),
    definition.attribute_definition("author_id", types.integer,
      { not_null = true }),
    definition.primary_key({ "id" }),
    definition.unique({ "isbn" }),
    definition.foreign_key({ "author_id" }, "authors", { "id" })))
end

function CreateBooks:down(context)
  context:execute(definition.drop_relation("books"))
end

return core.finalise(CreateBooks)
