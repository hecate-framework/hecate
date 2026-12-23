rockspec_format = "3.0"
package = "hecate-migration"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-migration.git",
}

description = {
  summary = "Versioned, reversible database schema migrations with checksums and CLI integration.",
  homepage = "https://github.com/hecate-framework/hecate",
  license = "MIT",
}

dependencies = {
  "lua >= 5.5, < 5.6",
  "hecate-core",
  "hecate-sql",
  "hecate-query",
  "hecate-log",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.migration"] = "src/hecate/migration/init.lua",
    ["hecate.migration.errors"] = "src/hecate/migration/errors.lua",
    ["hecate.migration.migration"] = "src/hecate/migration/migration.lua",
    ["hecate.migration.migrator"] = "src/hecate/migration/migrator.lua",
    ["hecate.migration.sha256"] = "src/hecate/migration/sha256.lua",
  },
}
