rockspec_format = "3.0"
package = "hecate-sql"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-sql.git",
}

description = {
  summary = "Driver-agnostic SQL interfaces (drivers, connections, prepared statements, transactions and savepoints, connection pool, type mapping, instrumentation) and the translators from the query expression tree to each SQL dialect.",
  homepage = "https://github.com/hecate-framework/hecate",
  license = "MIT",
}

dependencies = {
  "lua >= 5.5, < 5.6",
  "hecate-core",
  "hecate-reactor",
  "hecate-net",
  "hecate-log",
  "hecate-query",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.sql"] = "src/hecate/sql/init.lua",
    ["hecate.sql.conformance"] = "src/hecate/sql/conformance.lua",
    ["hecate.sql.dialect"] = "src/hecate/sql/dialect/init.lua",
    ["hecate.sql.dialect.postgresql"] = "src/hecate/sql/dialect/postgresql.lua",
    ["hecate.sql.dialect.mysql"] = "src/hecate/sql/dialect/mysql.lua",
    ["hecate.sql.dialect.mariadb"] = "src/hecate/sql/dialect/mariadb.lua",
    ["hecate.sql.dialect.sqlite"] = "src/hecate/sql/dialect/sqlite.lua",
    ["hecate.sql.dialect.sqlserver"] = "src/hecate/sql/dialect/sqlserver.lua",
    ["hecate.sql.translator"] = "src/hecate/sql/translator.lua",
    ["hecate.sql.fake"] = "src/hecate/sql/fake.lua",
    ["hecate.sql.evaluator"] = "src/hecate/sql/evaluator.lua",
    ["hecate.sql.instrumentation"] = "src/hecate/sql/instrumentation.lua",
    ["hecate.sql.pool"] = "src/hecate/sql/pool.lua",
    ["hecate.sql.transaction"] = "src/hecate/sql/transaction.lua",
    ["hecate.sql.types"] = "src/hecate/sql/types.lua",
    ["hecate.sql.fixture"] = "src/hecate/sql/fixture.lua",
    ["hecate.sql.errors"] = "src/hecate/sql/errors.lua",
    ["hecate.sql.interfaces"] = "src/hecate/sql/interfaces.lua",
    ["hecate.sql.null"] = "src/hecate/sql/null.lua",
    ["hecate.sql.placeholders"] = "src/hecate/sql/placeholders.lua",
    ["hecate.sql.result_set"] = "src/hecate/sql/result_set.lua",
    ["hecate.sql.url"] = "src/hecate/sql/url.lua",
  },
}
