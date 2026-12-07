local test = require("hecate.test")
local affected = require("lib.affected")
local T = test.Case("AffectedTest")

local deps = { core = {}, json = { "core" }, http = { "json" }, router = { "core" } }

function T:test_reverse_dependencies()
  local r = affected.compute({ "packages/json/src/x.lua" }, deps)
  self:assert_equal("http,json", table.concat(r, ","))
end
function T:test_tooling_change_affects_all()
  self:assert_equal(4, #affected.compute({ "tools/run.lua" }, deps))
end
function T:test_docs_only_affects_none()
  self:assert_equal(0, #affected.compute({ "docs/roadmap.md", "README.md" }, deps))
end
function T:test_an_example_change_affects_the_kernel_it_runs_on()
  -- The examples are applications of the kernel; CI runs them in the run of `kernel` (ci.yml).
  local graph = { core = {}, kernel = { "core" }, app = { "kernel" } }
  self:assert_equal("app,kernel", table.concat(affected.compute({ "examples/hello/src/hello/init.lua" }, graph), ","))
  self:assert_equal("app,kernel", table.concat(affected.compute({ "examples/hello/tests/hello_test.lua" }, graph), ","))
end
function T:test_an_example_readme_affects_none()
  local graph = { core = {}, kernel = { "core" } }
  self:assert_equal(0, #affected.compute({ "examples/hello/README.md", "examples/README.md" }, graph))
end
function T:test_the_site_of_an_example_affects_doc_markdown_included()
  local graph = { core = {}, kernel = { "core" }, doc = { "core" } }
  self:assert_equal("doc", table.concat(affected.compute({ "examples/hello/docs/en/index.md" }, graph), ","))
  self:assert_equal("doc", table.concat(affected.compute({ "examples/hello/docs/public/logo.svg" }, graph), ","))
  self:assert_equal("doc,kernel", table.concat(affected.compute({ "examples/hello/docs/en/index.md", "examples/hello/main.lua" }, graph), ","))
end
function T:test_needs_follows_dependencies_transitively()
  local graph = { core = {}, json = { "core" }, http = { "json" }, router = { "core" }, app = { "http", "router" } }
  self:assert_true(affected.needs({ "json" }, "json", graph))
  self:assert_true(affected.needs({ "http" }, "json", graph))
  self:assert_true(affected.needs({ "router", "app" }, "json", graph))
  self:assert_false(affected.needs({ "router", "core" }, "json", graph))
  self:assert_false(affected.needs({}, "json", graph))
  self:assert_false(affected.needs({ "unknown" }, "json", graph))
end
function T:test_a_change_of_the_data_rock_affects_its_dependants_by_the_hyphenated_name()
  local graph = { core = {}, ["unicode-data"] = {}, unicode = { "core", "unicode-data" }, doc = { "unicode" }, json = { "core" } }
  local list = affected.compute({ "packages/unicode-data/src/hecate/unicode_data/decomposition.lua" }, graph)
  self:assert_equal("doc,unicode,unicode-data", table.concat(list, ","))
end
function T:test_extra_edges_make_a_package_need_what_it_runs()
  local graph = { core = {}, http = { "core" }, doc = { "core" }, cli = { "core" } }
  self:assert_false(affected.needs({ "cli" }, "http", graph))
  local with = affected.with_edges(graph, { cli = { "http", "doc", "missing" }, absent = { "http" } })
  self:assert_true(affected.needs({ "cli" }, "http", with))
  self:assert_true(affected.needs({ "cli" }, "doc", with))
  self:assert_equal("core", table.concat(graph.cli, ","))   -- the graph given is not changed
  self:assert_equal("core,http,doc", table.concat(with.cli, ","))
end
return require("hecate.core").finalise(T)
