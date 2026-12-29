-- How a parameter travels: a list becomes a PostgreSQL array literal and a
-- value class its canonical text; the server parses both.
local sql = require("hecate.sql")
local codecs = require("hecate.postgresql.codecs")

print(codecs.array_literal({ "a,b", 'say "hi"', sql.NULL }))
-- Prints: {"a,b","say \"hi\"",NULL}
print(codecs.encode(sql.Decimal("-12.50")), codecs.encode(sql.Date(2024, 2, 29)))
-- Prints: -12.50	2024-02-29
