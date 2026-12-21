-- Statements change data: insert, update, delete. They are nodes, not
-- queries, and none is silent: an update or a delete says `where` or
-- `unrestricted()`, and `check()` refuses a statement that says neither.
local query = require("hecate.query")

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })

local insert = query.insert(users, { "email", "active" })
  :values({ "a@example.org", true }, { "b@example.org", query.default })
  :returning(users.id)
print(insert.kind, #insert.tuples)
-- Prints: insert	2

local update = query.update(users, { active = false })
  :where(users.email:equals("a@example.org"))
print(update.kind, update.predicate.kind)
-- Prints: update	comparison

-- An update with no `where` is not silently unrestricted: it is incomplete.
local _, incomplete = pcall(function() return query.delete(users):check() end)
print(incomplete.context.reason, incomplete.context.missing)
-- Prints: incomplete_statement	where

-- `unrestricted()` says that every tuple is meant.
print(query.delete(users):unrestricted():check().covers_all)
-- Prints: true

-- A boolean literal restricts nothing, so `where(true)` is refused.
local _, constant = pcall(function() return query.delete(users):where(true) end)
print(constant.context.reason)
-- Prints: constant_predicate

-- A closed relation refuses a name it does not declare.
local _, unknown = pcall(function() return query.insert(users, { "emial" }) end)
print(unknown.context.reason)
-- Prints: unknown_attribute
