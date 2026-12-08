-- The project file of this repository: what `hecate test` needs to run the tests of every package (and of `tools` and the
-- examples) from a checkout. The module path holds the sources of all the packages, so that a package finds its dependencies.
return {
  name = "hecate-monorepo",
  lua = "5.5",
  test = {
    module_path = { "packages/*/src", "tools", ".hecate/rocks/share/lua/5.5", "spikes/rocks/share/lua/5.5" },
    native_path = { ".hecate/rocks/lib/lua/5.5", "spikes/rocks/lib/lua/5.5" },
    timeout = 120,
    -- pure tests run together; integration tests (sockets, processes, services) and the examples run one at a time, after them
    stages = { { match = { "/tests/unit/", "/tests/conformance/", "^tools/tests/" }, jobs = 4 } },
  },
}
