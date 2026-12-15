-- `encode` writes a document with canonically ordered members, so two equal
-- documents give the same bytes, whatever the order they were built in.
local openapi = require("hecate.openapi")

local document = { openapi = openapi.VERSION, info = { version = "1.0.0", title = "Shop" } }
print(openapi.encode(document))
-- Prints: {"info":{"title":"Shop","version":"1.0.0"},"openapi":"3.1.0"}
