-- A selection (SQL `WHERE`) and a projection (SQL `SELECT`) build an
-- immutable value; every literal is a bound parameter. `query.relation` gives
-- the attributes of a relation, `query.from` starts the query over it.
local query = require("hecate.query")

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })
local q = query.from(users)
  :selection(users.active:equals(true))
  :projection(users.id, users.email)
  :ordering(users.id:descending())
  :limit(20)

print(q.kind)
-- Prints: limit
local selected = query.from(users):selection(users.active:equals(true))
local predicate = selected.predicate --[[@as hecate.query.Comparison]]
print(predicate.right.kind)
-- Prints: parameter
print((predicate.right --[[@as hecate.query.Parameter]]).value)
-- Prints: true

-- Building never changes the receiver: the relation is still the bare one.
print(query.from(users).kind)
-- Prints: relation

-- A namespace holds only attributes, so no attribute name is refused: `name`,
-- `kind` and `limit` are attributes like any other.
local author = query.relation("author")
print(author.name.name, author.kind.name, author.limit.name)
-- Prints: name	kind	limit

-- With `attribute_names` the namespace is closed: an unknown attribute raises.
local _, err = pcall(function() return users.emial end)
print(err.context.reason)
-- Prints: unknown_attribute
