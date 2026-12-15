-- A page starts with a front matter block between two `---` lines; `parse`
-- returns its fields and the body that follows.
local doc = require("hecate.doc")

local fields, body = doc.front_matter.parse("---\ntitle: Hello\n---\nBody\n")
print(fields.title)
-- Prints: Hello
print((body:gsub("%s+$", "")))
-- Prints: Body
