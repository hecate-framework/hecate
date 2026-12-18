-- The type mapping: values the server sends become Lua values (a
-- `numeric` is a `Decimal`, never a float; NULL is `sql.NULL`), and Lua
-- values are encoded for the type the server inferred.
local sql = require("hecate.sql")
local codecs = require("hecate.postgresql.codecs")

local list = codecs.decode(1007, 0, "{1,2,NULL}") -- an int4[] in text format
print(#list, list[2], list[3] == sql.NULL)
-- Prints: 3	2	true
print(codecs.decode(1700, 0, "-12.50").text)
-- Prints: -12.50
print(tostring(codecs.decode(1082, 0, "2024-02-29")))
-- Prints: 2024-02-29
print(codecs.array_literal({ "a,b", 'say "hi"', sql.NULL }))
-- Prints: {"a,b","say \"hi\"",NULL}
