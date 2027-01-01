local core = require("hecate.core")
local query = require("hecate.query")
local migration = require("hecate.migration")

local definition = query.definition
local types = definition.types

local CreateAuthors = core.class("CreateAuthors", migration.Migration)

function CreateAuthors:up(context)
  context:execute(definition.create_relation("authors",
    definition.attribute_definition("id", types.integer,
      { identity = true, not_null = true }),
    definition.attribute_definition("name", types.varchar(80),
      { not_null = true }),
    definition.primary_key({ "id" })))
end

function CreateAuthors:down(context)
  context:execute(definition.drop_relation("authors"))
end

return core.finalise(CreateAuthors)
