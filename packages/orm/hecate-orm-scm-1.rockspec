rockspec_format = "3.0"
package = "hecate-orm"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-orm.git",
}

description = {
  summary = "Object-relational mapper: data mapper with unit of work, identity map, associations and repositories.",
  homepage = "https://github.com/hecate-framework/hecate",
  license = "MIT",
}

dependencies = {
  "lua >= 5.5, < 5.6",
  "hecate-core",
  "hecate-reactor",
  "hecate-sql",
  "hecate-query",
  "hecate-schema",
  "hecate-log",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.orm"] = "src/hecate/orm/init.lua",
    ["hecate.orm.unit_of_work"] = "src/hecate/orm/unit_of_work.lua",
    ["hecate.orm.loading"] = "src/hecate/orm/loading.lua",
    ["hecate.orm.repository"] = "src/hecate/orm/repository.lua",
    ["hecate.orm.metadata"] = "src/hecate/orm/metadata.lua",
  },
}
