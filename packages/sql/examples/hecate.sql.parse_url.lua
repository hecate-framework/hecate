-- A connection URL names the driver;
-- `redact_url` hides the password so the URL can be logged.
local sql = require("hecate.sql")

local url = "postgresql://app:s3cret@db.example.org:5433/bookshelf"
print(sql.parse_url(url).host)
-- Prints: db.example.org
print(sql.redact_url(url))
-- Prints: postgresql://app:***@db.example.org:5433/bookshelf
