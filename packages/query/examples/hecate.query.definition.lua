-- The database-schema definition API: the relations, constraints and indexes
-- of a database, as nodes. Nothing is rendered or run here; `hecate.sql`
-- renders them and `hecate.migration` sequences them.
local query = require("hecate.query")

local definition = query.definition
local types = definition.types

local accounts = definition.create_relation("accounts",
  definition.attribute_definition("id", types.big_integer, { identity = true, not_null = true }),
  definition.attribute_definition("owner", types.varchar(80), { not_null = true }),
  definition.attribute_definition("balance", types.decimal(12, 2), { default = 0 }),
  definition.primary_key({ "id" }),
  definition.check(query.relation("accounts").balance:greater_than_or_equal(0)))
print(accounts.kind, #accounts.attributes, #accounts.constraints)
-- Prints: create_relation	3	2

-- A definition binds nothing: the literal of a default is a constant node,
-- written inline by the translator, never a bound parameter.
print(accounts.attributes[3].default.kind)
-- Prints: constant

-- A definition is a statement but not a query.
print(accounts.is_statement, accounts.is_query)
-- Prints: true	nil

-- Only integer types can be an identity.
local _, misuse = pcall(function()
  return definition.attribute_definition("name", types.text, { identity = true })
end)
print(misuse.context.reason)
-- Prints: identity_misuse

-- A constraint that names an attribute that is not defined is refused.
local _, unknown = pcall(function()
  return definition.create_relation("t",
    definition.attribute_definition("id", types.integer), definition.primary_key({ "nope" }))
end)
print(unknown.context.reason)
-- Prints: unknown_attribute
