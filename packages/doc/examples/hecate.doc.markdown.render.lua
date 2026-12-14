-- `markdown.render` turns a Markdown source into HTML.
local doc = require("hecate.doc")

local result = doc.markdown.render("Some *emphasis* and `code`.")
print((result.html:gsub("%s+$", "")))
-- Prints: <p>Some <em>emphasis</em> and <code>code</code>.</p>
