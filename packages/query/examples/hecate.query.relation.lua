-- A selection (SQL `WHERE`) and a projection (SQL `SELECT`) build an
-- immutable value; every literal is a bound parameter.
local query = require("hecate.query")

local users = query.relation("users", { "id", "email", "active" })
local q = users
  :selection(users.active:equals(true))
  :projection(users.id, users.email)
  :ordering(users.id:descending())
  :limit(20)

print(q.kind)
-- Prints: limit
local selected = users:selection(users.active:equals(true))
local predicate = selected.predicate --[[@as hecate.query.Comparison]]
print(predicate.right.kind)
-- Prints: parameter
print((predicate.right --[[@as hecate.query.Parameter]]).value)
-- Prints: true

-- Building never changes the receiver: `users` is still the bare relation.
print(users.kind)
-- Prints: relation
