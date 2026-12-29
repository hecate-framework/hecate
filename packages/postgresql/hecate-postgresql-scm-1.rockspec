rockspec_format = "3.0"
package = "hecate-postgresql"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-postgresql.git",
}

description = {
  summary = "PostgreSQL driver: hecate.sql over the Rust library tokio-postgres.",
  homepage = "https://github.com/hecate-framework/hecate",
  license = "MIT",
}

dependencies = {
  "lua >= 5.5, < 5.6",
  "hecate-core",
  "hecate-reactor",
  "hecate-net",
  "hecate-sql",
  "hecate-log",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.postgresql"] = "src/hecate/postgresql/init.lua",
    ["hecate.postgresql.codecs"] = "src/hecate/postgresql/codecs.lua",
    ["hecate.postgresql.connect"] = "src/hecate/postgresql/connect.lua",
    ["hecate.postgresql.connection"] = "src/hecate/postgresql/connection.lua",
    ["hecate.postgresql.driver"] = "src/hecate/postgresql/driver.lua",
    ["hecate.postgresql.errors"] = "src/hecate/postgresql/errors.lua",
    ["hecate.postgresql.events"] = "src/hecate/postgresql/events.lua",
  },
}
