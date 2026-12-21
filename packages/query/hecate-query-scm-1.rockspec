rockspec_format = "3.0"
package = "hecate-query"
version = "scm-1"

source = {
  url = "git+https://github.com/hecate-framework/hecate-query.git",
}

description = {
  summary = "Query builder using relational-algebra vocabulary (projection, selection, join, rename, union) and the database-schema definition API, independent of any dialect.",
  homepage = "https://github.com/hecate-framework/hecate",
  license = "MIT",
}

dependencies = {
  "lua >= 5.5, < 5.6",
  "hecate-core",
}

build = {
  type = "builtin",
  modules = {
    ["hecate.query"] = "src/hecate/query/init.lua",
    ["hecate.query.errors"] = "src/hecate/query/errors.lua",
    ["hecate.query.expression"] = "src/hecate/query/expression.lua",
    ["hecate.query.node"] = "src/hecate/query/node.lua",
    ["hecate.query.aggregate"] = "src/hecate/query/aggregate.lua",
    ["hecate.query.namespace"] = "src/hecate/query/namespace.lua",
    ["hecate.query.query_expression"] = "src/hecate/query/query_expression.lua",
    ["hecate.query.statement"] = "src/hecate/query/statement.lua",
    ["hecate.query.data_type"] = "src/hecate/query/data_type.lua",
    ["hecate.query.definition"] = "src/hecate/query/definition.lua",
    ["hecate.query.evaluator_interface"] = "src/hecate/query/evaluator_interface.lua",
    ["hecate.query.plan_value"] = "src/hecate/query/plan_value.lua",
    ["hecate.query.evaluator_golden"] = "src/hecate/query/evaluator_golden.lua",
    ["hecate.query.evaluator_conformance"] = "src/hecate/query/evaluator_conformance.lua",
  },
}
