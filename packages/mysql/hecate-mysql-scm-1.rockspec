rockspec_format = "3.0"
package = "hecate-mysql"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-mysql.git",
}

description = {
  summary = "MySQL and MariaDB driver: hecate.sql over the Rust library sqlx.",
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
    ["hecate.mysql"] = "src/hecate/mysql/init.lua",
    ["hecate.mysql.codecs"] = "src/hecate/mysql/codecs.lua",
    ["hecate.mysql.connect"] = "src/hecate/mysql/connect.lua",
    ["hecate.mysql.connection"] = "src/hecate/mysql/connection.lua",
    ["hecate.mysql.driver"] = "src/hecate/mysql/driver.lua",
    ["hecate.mysql.errors"] = "src/hecate/mysql/errors.lua",
  },
}
