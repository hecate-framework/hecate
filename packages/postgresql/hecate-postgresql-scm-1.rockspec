rockspec_format = "3.0"
package = "hecate-postgresql"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-postgresql.git",
}

description = {
  summary = "PostgreSQL driver implementing the frontend/backend protocol v3 in Lua.",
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
  "luasodium",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.postgresql"] = "src/hecate/postgresql/init.lua",
    ["hecate.postgresql.backend"] = "src/hecate/postgresql/backend.lua",
    ["hecate.postgresql.codecs"] = "src/hecate/postgresql/codecs.lua",
    ["hecate.postgresql.connect"] = "src/hecate/postgresql/connect.lua",
    ["hecate.postgresql.connection"] = "src/hecate/postgresql/connection.lua",
    ["hecate.postgresql.crypto"] = "src/hecate/postgresql/crypto.lua",
    ["hecate.postgresql.driver"] = "src/hecate/postgresql/driver.lua",
    ["hecate.postgresql.errors"] = "src/hecate/postgresql/errors.lua",
    ["hecate.postgresql.events"] = "src/hecate/postgresql/events.lua",
    ["hecate.postgresql.input"] = "src/hecate/postgresql/input.lua",
    ["hecate.postgresql.messages"] = "src/hecate/postgresql/messages.lua",
    ["hecate.postgresql.scram"] = "src/hecate/postgresql/scram.lua",
    ["hecate.postgresql.scripted"] = "src/hecate/postgresql/scripted.lua",
  },
}
