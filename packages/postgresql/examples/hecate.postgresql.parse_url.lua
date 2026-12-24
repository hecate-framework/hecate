-- A PostgreSQL URL gives the options of `postgresql.connect`.
-- `sslmode` says whether TLS is used (`require`, `verify-ca` and
-- `verify-full` all verify the certificate).
local postgresql = require("hecate.postgresql")

local options = postgresql.parse_url("postgresql://app:s3cret@db.example.org:5433/bookshelf?sslmode=require&application_name=web")
print(options.host, options.port, options.database)
-- Prints: db.example.org	5433	bookshelf
print(options.user, options.tls, options.application_name)
-- Prints: app	true	web
