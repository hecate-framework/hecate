---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field
local test = require("hecate.test")
local mirrors = require("lib.mirrors")
local task = require("tasks.mirrors")
local T = test.Case("MirrorsTest")

local README = "# `hecate-router`\n\n> Radix-tree router.\n\n| | |\n"

--- A fake API over a table { [name] = settings }; records the calls.
local function fake(repos)
  local api = { calls = {}, repos = repos }
  function api.get(name) local r = repos[name]; if r then return r end return nil, "missing" end
  function api.create(name, s) api.calls[#api.calls + 1] = "create " .. name; repos[name] = { topics = {} }; return true end
  function api.patch(name, s, keys)
    api.calls[#api.calls + 1] = "patch " .. name .. " " .. table.concat(keys, ",")
    for _, k in ipairs(keys) do repos[name][k] = s[k] end
    return true
  end
  function api.set_topics(name, topics) api.calls[#api.calls + 1] = "topics " .. name; repos[name].topics = topics; return true end
  return api
end

function T:test_description_uses_the_readme_quotation()
  self:assert_equal(mirrors.description(README, "router"), "Radix-tree router. Read-only mirror of the Hecate monorepo.")
  self:assert_true(mirrors.description(nil, "x"):find("Hecate x package", 1, true) ~= nil)
end

function T:test_desired_disables_issues_wiki_projects()
  local d = mirrors.desired("router", README)
  self:assert_false(d.has_issues)
  self:assert_false(d.has_wiki)
  self:assert_false(d.has_projects)
  self:assert_equal(table.concat(d.topics, ","), "hecate,hecate-router,lua,read-only-mirror")
end

function T:test_diff_is_empty_for_equal_settings()
  local d = mirrors.desired("router", README)
  local problems = mirrors.diff(d, mirrors.desired("router", README))
  self:assert_equal(#problems, 0)
end

function T:test_diff_names_each_difference()
  local d = mirrors.desired("router", README)
  local actual = mirrors.desired("router", README)
  actual.has_issues = true
  actual.topics = { "lua" }
  local problems, keys, topics = mirrors.diff(d, actual)
  self:assert_equal(#problems, 2)
  self:assert_equal(table.concat(keys, ","), "has_issues")
  self:assert_true(topics)
end

function T:test_the_meta_rock_has_no_mirror()
  self:assert_false(mirrors.is_mirrored("hecate"))
  self:assert_true(mirrors.is_mirrored("hecate-router") and mirrors.is_mirrored("core"))
  local kept, skipped = mirrors.partition({ "core", "hecate", "router" })
  self:assert_equal(table.concat(kept, ","), "core,router")
  self:assert_equal(table.concat(skipped, ","), "hecate")
end

function T:test_ensure_never_creates_hecate_hecate()
  local api = fake({})
  local result = task.run({ root = ".hecate/none", api = api, args = { "ensure", "--package", "hecate", "--package", "router" } })
  self:assert_true(result.ok, table.concat(result.problems, "\n"))
  self:assert_equal(table.concat(api.calls, ";"):find("hecate-hecate", 1, true), nil)
  self:assert_equal(api.calls[1], "create hecate-router")
  local all = task.packages(".")
  for _, p in ipairs(all) do self:assert_true(p ~= "hecate") end
end

function T:test_parse_args()
  self:assert_equal(task.parse_args({ "ensure", "--package", "a", "--dry-run" }).packages[1], "a")
  self:assert_nil((task.parse_args({ "other" })))
  self:assert_nil((task.parse_args({ "ensure", "--org", "bad org" })))
  self:assert_nil((task.parse_args({ "ensure", "--wat" })))
end

function T:test_ensure_creates_a_missing_mirror_then_is_idempotent()
  local api = fake({})
  local ctx = { root = ".hecate/none", api = api, args = { "ensure", "--package", "router" } }
  local report = task.run(ctx)
  self:assert_true(report.ok)
  self:assert_equal(report.data[1].status, "created")
  self:assert_equal(api.calls[1], "create hecate-router")
  api.repos["hecate-router"] = mirrors.desired("router", nil)
  local before = #api.calls
  local again = task.run(ctx)
  self:assert_equal(again.data[1].status, "up-to-date")
  self:assert_equal(#api.calls, before)
end

function T:test_ensure_also_creates_the_homebrew_tap_with_issues_on()
  local api = fake({})
  local result = task.run({ root = ".hecate/none", api = api, args = { "ensure" } })
  self:assert_true(result.ok, table.concat(result.problems, "\n"))
  local created = false
  for _, c in ipairs(api.calls) do if c == "create homebrew-hecate" then created = true end end
  self:assert_true(created)
  self:assert_equal(mirrors.tap_desired().has_issues, true)
  self:assert_equal(mirrors.diff(mirrors.tap_desired(), mirrors.tap_desired()) ~= nil, true)
end

function T:test_a_selection_of_packages_leaves_the_tap_alone()
  local api = fake({})
  task.run({ root = ".hecate/none", api = api, args = { "ensure", "--package", "router" } })
  for _, c in ipairs(api.calls) do self:assert_true(not c:find("homebrew", 1, true)) end
end

function T:test_ensure_repairs_settings_and_dry_run_changes_nothing()
  local broken = mirrors.desired("router", nil)
  broken.has_wiki = true
  local api = fake({ ["hecate-router"] = broken })
  local dry = task.run({ root = ".hecate/none", api = api, args = { "ensure", "--package", "router", "--dry-run" } })
  self:assert_equal(dry.data[1].status, "would update")
  self:assert_equal(#api.calls, 0)
  local real = task.run({ root = ".hecate/none", api = api, args = { "ensure", "--package", "router" } })
  self:assert_equal(real.data[1].status, "updated")
  self:assert_equal(api.calls[1], "patch hecate-router has_wiki")
end

return require("hecate.core").finalise(T)
