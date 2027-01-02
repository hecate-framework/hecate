rockspec_format = "3.0"
package = "hecate-sqlite"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-sqlite.git",
}

description = {
  summary = "SQLite driver: hecate.sql over the Rust library rusqlite, one worker thread per connection.",
  homepage = "https://github.com/hecate-framework/hecate",
  license = "MIT",
}

dependencies = {
  "lua >= 5.5, < 5.6",
  "hecate-core",
  "hecate-reactor",
  "hecate-net",
  "hecate-sql",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.sqlite"] = "src/hecate/sqlite/init.lua",
    ["hecate.sqlite.codecs"] = "src/hecate/sqlite/codecs.lua",
    ["hecate.sqlite.connect"] = "src/hecate/sqlite/connect.lua",
    ["hecate.sqlite.connection"] = "src/hecate/sqlite/connection.lua",
    ["hecate.sqlite.driver"] = "src/hecate/sqlite/driver.lua",
    ["hecate.sqlite.errors"] = "src/hecate/sqlite/errors.lua",
  },
}
