rockspec_format = "3.0"
package = "hecate-sqlite"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-sqlite.git",
}

description = {
  summary = "SQLite driver: C binding to the vendored amalgamation, executed on the libuv thread pool.",
  homepage = "https://github.com/hecate-framework/hecate",
  license = "MIT",
}

dependencies = {
  "lua >= 5.5, < 5.6",
  "hecate-core",
  "hecate-reactor",
  "hecate-sql",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.sqlite"] = "src/hecate/sqlite/init.lua",
    ["hecate.sqlite.native"] = {
      sources = { "csrc/native.c", "csrc/vendor/sqlite3.c" },
      defines = { "SQLITE_THREADSAFE=1", "SQLITE_OMIT_LOAD_EXTENSION", "SQLITE_DQS=0", "SQLITE_DEFAULT_FOREIGN_KEYS=0" },
    },
  },
}
