local test = require("harness.test")
local util = require("lib.util")
local task = require("tasks.release")
local T = test.Case("ReleaseTest")

local GOOD = "# Changelog\n\n## [Unreleased] — Lua 5.5\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n### Added\n\n- `core`: first.\n"

local function write(path, data)
  util.mkdir(path:match("^(.*)/[^/]*$"))
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

function T:set_up()
  self.root = assert(util.make_temp_dir(".hecate/tmp", "release-test"))
  write(self.root .. "/VERSION", "0.1.0\n")
  write(self.root .. "/CHANGELOG.md", GOOD)
  write(self.root .. "/website/user/en/reference/compatibility.md", "| Hecate | Lua |\n|---|---|\n| 0.x | 5.5 |\n")
  write(self.root .. "/docs/adr/README.md", "| [0011](0011-x.md) | ORM follows Data Mapper | Proposed |\n| [0001](0001-x.md) | Lua | Accepted |\n")
end

function T:tear_down() util.remove_tree(self.root) end

function T:test_the_compatibility_page_needs_a_row_naming_the_lua_line()
  self:assert_equal(0, #task.compatibility_problems("| 0.x | 5.5 |\n", "0.4.2rc1", "5.5"))
  self:assert_equal(1, #task.compatibility_problems("| 0.x | 5.4 |\n", "0.4.2", "5.5"))
  self:assert_equal(1, #task.compatibility_problems("| 1.x | 5.5 |\n", "0.4.2", "5.5"))
  write(self.root .. "/website/user/en/reference/compatibility.md", "nothing\n")
  local report = task.run({ root = self.root, args = { "verify", "--skip-gates" } })
  self:assert_true(not report.ok)
end

function T:test_a_releasable_tree_passes()
  local report = task.run({ root = self.root, args = { "verify", "--skip-gates" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal("0.1.0", report.data.version)
  self:assert_equal("0011 ORM follows Data Mapper", report.data.proposed[1])
  self:assert_equal(1, #report.data.proposed)
end

function T:test_a_missing_version_section_is_reported()
  write(self.root .. "/VERSION", "0.2.0\n")
  local report = task.run({ root = self.root, args = { "verify", "--skip-gates" } })
  self:assert_false(report.ok)
  self:assert_true(report.problems[1]:find("[0.2.0]", 1, true) ~= nil)
end

function T:test_unreleased_entries_and_a_missing_lua_line_are_reported()
  write(self.root .. "/CHANGELOG.md", "## [Unreleased] — Lua 5.5\n\n- `core`: pending.\n\n## [0.1.0] — 2026-12-01\n\n- `core`: first.\n")
  local report = task.run({ root = self.root, args = { "verify", "--skip-gates" } })
  self:assert_equal(2, #report.problems)
end

function T:test_a_failing_gate_fails_the_task()
  local gates = {}
  for _, name in ipairs(task.GATES) do gates[name] = function() return { ok = true, problems = {} } end end
  gates["check-versions"] = function() return { ok = false, problems = { "rockspec differs" } } end
  local report = task.run({ root = self.root, args = { "verify" }, gates = gates })
  self:assert_false(report.ok)
  self:assert_equal("check-versions: rockspec differs", report.problems[1])
end

function T:test_prepare_moves_the_unreleased_entries_to_a_dated_section()
  write(self.root .. "/CHANGELOG.md", "# Changelog\n\n## [Unreleased] — Lua 5.5\n\n### Added\n\n- `core`: pending.\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n- `core`: first.\n")
  local report = task.run({ root = self.root, args = { "prepare", "0.2.0" }, today = "2026-12-24" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local changelog = assert(io.open(self.root .. "/CHANGELOG.md", "rb")):read("a")
  self:assert_true(changelog:find("## [Unreleased] — Lua 5.5\n\n## [0.2.0] — 2026-12-24 — Lua 5.5\n\n### Added\n\n- `core`: pending.", 1, true) ~= nil)
  self:assert_equal("0.2.0\n", assert(io.open(self.root .. "/VERSION", "rb")):read("a"))
  self:assert_true(task.run({ root = self.root, args = { "verify", "--skip-gates" } }).ok)
end

function T:test_prepare_sets_the_version_field_of_the_modules()
  write(self.root .. "/packages/core/hecate-core-scm-1.rockspec", 'package = "hecate-core"\nversion = "scm-1"\n')
  write(self.root .. "/packages/core/src/hecate/core/init.lua", 'local core = {\n  version = "0.1.0",\n  other = 1,\n}\nreturn core\n')
  write(self.root .. "/CHANGELOG.md", "## [Unreleased] — Lua 5.5\n\n- `core`: pending.\n")
  local report = task.run({ root = self.root, args = { "prepare", "0.2.0" }, today = "2026-12-24" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local text = assert(io.open(self.root .. "/packages/core/src/hecate/core/init.lua", "rb")):read("a")
  self:assert_equal('local core = {\n  version = "0.2.0",\n  other = 1,\n}\nreturn core\n', text)
end

function T:test_prepare_refuses_a_bad_version_an_empty_unreleased_and_a_version_going_back()
  self:assert_false(task.run({ root = self.root, args = { "prepare", "v1.0" } }).ok)
  self:assert_false(task.run({ root = self.root, args = { "prepare", "0.2.0" }, today = "2026-12-24" }).ok)
  write(self.root .. "/CHANGELOG.md", "## [Unreleased] — Lua 5.5\n\n- `core`: pending.\n\n## [0.1.0] — 2026-12-01 — Lua 5.5\n\n- `core`: first.\n")
  self:assert_false(task.run({ root = self.root, args = { "prepare", "0.1.0" }, today = "2026-12-24" }).ok)
end

function T:test_other_subcommands_are_refused()
  self:assert_false(task.run({ root = self.root, args = { "binaries" } }).ok)
end

function T:test_sign_writes_sorted_checksums_and_skips_itself()
  write(self.root .. "/art/b.txt", "abc")
  write(self.root .. "/art/a.txt", "")
  write(self.root .. "/art/sub/c.txt", "x")
  local report = task.run({ root = self.root, args = { "sign", "art" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal(2, report.data.files)
  local f = assert(io.open(self.root .. "/art/SHA256SUMS", "rb"))
  local text = f:read("a")
  f:close()
  self:assert_equal("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  a.txt\n"
    .. "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  b.txt\n", text)
  -- a second run does not checksum the checksum file
  self:assert_equal(2, task.run({ root = self.root, args = { "sign", "art" } }).data.files)
end

function T:test_sign_needs_a_directory_with_files()
  self:assert_false(task.run({ root = self.root, args = { "sign" } }).ok)
  self:assert_false(task.run({ root = self.root, args = { "sign", "missing" } }).ok)
  util.mkdir(self.root .. "/empty")
  self:assert_false(task.run({ root = self.root, args = { "sign", "empty" } }).ok)
end

local ROCK = 'package = "hecate-net"\nversion = "scm-1"\ndescription = {\n  license = "MIT",\n}\ndependencies = {\n  "lua >= 5.5, < 5.6",\n  "hecate-core >= 0.1.0",\n}\n'

function T:test_sbom_lists_the_packages_and_their_dependencies()
  write(self.root .. "/packages/core/hecate-core-scm-1.rockspec", 'package = "hecate-core"\nversion = "scm-1"\ndescription = {\n  license = "MIT",\n}\ndependencies = {\n  "lua >= 5.5, < 5.6",\n}\n')
  write(self.root .. "/packages/net/hecate-net-scm-1.rockspec", ROCK)
  local report = task.run({ root = self.root, args = { "sbom" }, today = "2026-12-01" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal(2, report.data.packages)
  local f = assert(io.open(self.root .. "/" .. report.data.file, "rb"))
  local text = f:read("a")
  f:close()
  self:assert_true(text:find('"spdxVersion":"SPDX-2.3"', 1, true) ~= nil)
  self:assert_true(text:find('"versionInfo":"0.1.0"', 1, true) ~= nil)
  self:assert_true(text:find('"licenseDeclared":"MIT"', 1, true) ~= nil)
  self:assert_true(text:find('"relationshipType":"DEPENDS_ON"', 1, true) ~= nil)
  self:assert_true(text:find('"relatedSpdxElement":"SPDXRef-Package-hecate-core"', 1, true) ~= nil)
end

local LOCK = '# generated\nversion = 4\n\n[[package]]\nname = "autocfg"\nversion = "1.5.1"\nsource = "registry+https://github.com/rust-lang/crates.io-index"\nchecksum = "f2032f911046de80f0a198e0901378627c33f59ea0ac00e363d481118bd70a53"\n\n[[package]]\nname = "hecate_json"\nversion = "0.1.0"\ndependencies = [\n "autocfg",\n]\n'
local VENDORED = "# Vendored: yyjson\n\n- Upstream: <https://github.com/ibireme/yyjson>\n- Version: 0.10.0 (tag `0.10.0`)\n- License: MIT (see `LICENSE`)\n"

function T:test_sbom_lists_crates_and_vendored_libraries()
  write(self.root .. "/packages/json/hecate-json-scm-1.rockspec", 'package = "hecate-json"\nversion = "scm-1"\ndescription = {\n  license = "MIT",\n}\n')
  write(self.root .. "/packages/json/native/Cargo.lock", LOCK)
  write(self.root .. "/packages/json/csrc/vendor/VENDORED.md", VENDORED)
  local report = task.run({ root = self.root, args = { "sbom" }, today = "2026-12-01" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal(2, report.data.externals)
  local f = assert(io.open(self.root .. "/" .. report.data.file, "rb"))
  local text = f:read("a")
  f:close()
  self:assert_true(text:find('"referenceLocator":"pkg:cargo/autocfg@1.5.1"', 1, true) ~= nil)
  self:assert_true(text:find("f2032f911046de80f0a198e0901378627c33f59ea0ac00e363d481118bd70a53", 1, true) ~= nil)
  self:assert_true(text:find('"name":"yyjson"', 1, true) ~= nil)
  self:assert_true(text:find('"relationshipType":"CONTAINS"', 1, true) ~= nil)
  self:assert_true(text:find('"name":"hecate_json"', 1, true) == nil, "path crates are not third-party")
end

function T:test_sbom_without_packages_fails()
  self:assert_false(task.run({ root = self.root, args = { "sbom" } }).ok)
end

function T:test_rocks_come_after_their_dependencies()
  write(self.root .. "/packages/net/hecate-net-scm-1.rockspec", ROCK)
  write(self.root .. "/packages/core/hecate-core-scm-1.rockspec", 'package = "hecate-core"\nversion = "scm-1"\ndependencies = {\n  "lua >= 5.5, < 5.6",\n}\n')
  local report = task.run({ root = self.root, args = { "rocks", "--plan" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal("hecate-core", report.data.order[1])
  self:assert_equal("hecate-net 0.1.0-1", report.data.rocks[2])
end

function T:test_rocks_refuse_a_dependency_cycle_and_an_empty_tree()
  self:assert_false(task.run({ root = self.root, args = { "rocks" } }).ok)
  local plan = require("lib.rock_plan")
  local order, problem = plan.order({ { name = "a", depends = { "b" } }, { name = "b", depends = { "a" } } })
  self:assert_nil(order)
  self:assert_true((problem or ""):find("a, b", 1, true) ~= nil)
end

function T:test_packages_writes_the_formula_and_manifests_from_the_checksums()
  local pm = require("lib.package_manifests")
  local lines = {}
  for _, a in ipairs({ pm.archive_name("0.1.0-1", "darwin", "aarch64"), pm.archive_name("0.1.0-1", "darwin", "x86_64"),
    pm.archive_name("0.1.0-1", "linux", "aarch64"), pm.archive_name("0.1.0-1", "linux", "x86_64"),
    pm.archive_name("0.1.0-1", "windows", "x86_64", "zip") }) do
    lines[#lines + 1] = ("cd"):rep(32) .. "  " .. a
  end
  write(self.root .. "/dist/SHA256SUMS", table.concat(lines, "\n") .. "\n")
  local report = task.run({ root = self.root, args = { "packages", "dist", "--out=out" } })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_true(assert(io.open(self.root .. "/out/hecate.rb", "rb")):read("a"):find("class Hecate", 1, true) ~= nil)
  self:assert_true(util.is_dir(self.root .. "/out/winget"))
end

function T:test_packages_without_checksums_fails()
  local report = task.run({ root = self.root, args = { "packages", "dist" } })
  self:assert_false(report.ok)
end

return T
