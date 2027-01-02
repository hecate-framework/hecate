rockspec_format = "3.0"
package = "hecate-mongodb"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-mongodb.git",
}

description = {
  summary = "MongoDB driver (OP_MSG + BSON) and document mapper sharing the unit-of-work vocabulary.",
  homepage = "https://github.com/hecate-framework/hecate",
  license = "MIT",
}

dependencies = {
  "lua >= 5.5, < 5.6",
  "hecate-core",
  "hecate-reactor",
  "hecate-net",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.mongodb"] = "src/hecate/mongodb/init.lua",
    ["hecate.mongodb.bson"] = "src/hecate/mongodb/bson.lua",
    ["hecate.mongodb.bson.values"] = "src/hecate/mongodb/bson/values.lua",
    ["hecate.mongodb.client"] = "src/hecate/mongodb/client.lua",
    ["hecate.mongodb.collection"] = "src/hecate/mongodb/collection.lua",
    ["hecate.mongodb.cursor"] = "src/hecate/mongodb/cursor.lua",
    ["hecate.mongodb.internal.dial"] = "src/hecate/mongodb/internal/dial.lua",
    ["hecate.mongodb.internal.pool"] = "src/hecate/mongodb/internal/pool.lua",
    ["hecate.mongodb.connection"] = "src/hecate/mongodb/connection.lua",
    ["hecate.mongodb.errors"] = "src/hecate/mongodb/errors.lua",
    ["hecate.mongodb.internal.wire"] = "src/hecate/mongodb/internal/wire.lua",
  },
}
