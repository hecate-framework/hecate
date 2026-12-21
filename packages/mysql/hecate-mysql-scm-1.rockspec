rockspec_format = "3.0"
package = "hecate-mysql"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-mysql.git",
}

description = {
  summary = "MySQL and MariaDB driver implementing the client/server protocol in Lua, reporting a descriptor of its dialect, version and capabilities.",
  homepage = "https://github.com/hecate-framework/hecate",
  license = "MIT",
}

dependencies = {
  "lua >= 5.5, < 5.6",
  "hecate-core",
  "hecate-reactor",
  "hecate-net",
  "hecate-sql",
  "luasodium",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.mysql"] = "src/hecate/mysql/init.lua",
    ["hecate.mysql.auth"] = "src/hecate/mysql/auth.lua",
    ["hecate.mysql.connection"] = "src/hecate/mysql/connection.lua",
    ["hecate.mysql.crypto"] = "src/hecate/mysql/crypto.lua",
    ["hecate.mysql.driver"] = "src/hecate/mysql/driver.lua",
    ["hecate.mysql.errors"] = "src/hecate/mysql/errors.lua",
    ["hecate.mysql.messages"] = "src/hecate/mysql/messages.lua",
    ["hecate.mysql.packet"] = "src/hecate/mysql/packet.lua",
    ["hecate.mysql.scripted"] = "src/hecate/mysql/scripted.lua",
    ["hecate.mysql.testing"] = "src/hecate/mysql/testing.lua",
    ["hecate.mysql.text"] = "src/hecate/mysql/text.lua",
    ["hecate.mysql.binary"] = "src/hecate/mysql/binary.lua",
    ["hecate.mysql.statement"] = "src/hecate/mysql/statement.lua",
  },
}
