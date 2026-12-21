-- A join, a grouping and a having: the relational algebra (⋈, γ) in the
-- API of the query builder. Nothing is rendered here; `hecate.sql` does that.
local query = require("hecate.query")

local users = query.relation("users", { attribute_names = { "id", "email" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id", "total" } })

local revenue = query.from(users)
  :join(orders, orders.user_id:equals(users.id))
  :grouping(users.id)
  :having(query.sum(orders.total):greater_than(100))
  :projection(users.id, query.sum(orders.total):rename("revenue"))

print(revenue.kind)
-- Prints: projection
local having = revenue.input --[[@as hecate.query.Having]]
print(having.kind)
-- Prints: having
local grouping = having.input --[[@as hecate.query.Grouping]]
local join = grouping.input --[[@as hecate.query.Join]]
print(join.join_type)
-- Prints: inner

-- A sub-query is a value: the users that have an order.
local with_orders = query.from(users):selection(query.from(orders):selection(orders.user_id:equals(users.id)):exists())
print(with_orders.predicate.kind)
-- Prints: exists

-- A self-join needs an alias: the same relation under another name.
local managers = query.relation("users", { attribute_names = { "id", "email" }, alias = "managers" })
local pairs_of = query.from(users):join(managers, managers.id:equals(users.id))
print((pairs_of.right --[[@as hecate.query.Relation]]).alias)
-- Prints: managers
