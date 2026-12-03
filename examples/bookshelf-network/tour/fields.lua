-- The header fields of a message: case-insensitive names, several values for
-- one name, and a refusal of line breaks in a value. Run it from the project
-- directory: `hecate run tour/fields.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local http = require("hecate.http")

local fields = http.Fields()
fields:add("Set-Cookie", "shelf=poetry")
fields:add("set-cookie", "theme=dark")
print(fields:get("SET-COOKIE"), #fields:get_all("Set-Cookie"))
-- Prints: shelf=poetry	2

-- A line break in a value would end the field and start another one: the
-- classic way to inject a field into a response. `Fields` refuses it.
local ok, err = pcall(fields.set, fields, "X-Note", "one\r\nSet-Cookie: admin=1")
print(ok, core.name(err))
-- Prints: false	ArgumentError
print(#fields:get_all("Set-Cookie"))
-- Prints: 2
