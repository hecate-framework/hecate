---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field
local test = require("hecate.test")
local util = require("lib.util")
local split = require("tasks.split")
local task = require("tasks.check_mirrors")
local T = test.Case("CheckMirrorsTest")

local windows = util.is_windows()
local ENV = { GIT_AUTHOR_NAME = "T", GIT_AUTHOR_EMAIL = "t@example.invalid", GIT_COMMITTER_NAME = "T", GIT_COMMITTER_EMAIL = "t@example.invalid" }

local function absolute(path)
  if path:find("^/") or path:find("^%a:") then return path end
  return util.capture(windows and "cd" or "pwd"):gsub("\\", "/") .. "/" .. path
end

function T:set_up()
  self.base = absolute(assert(util.make_temp_dir(".hecate/tmp", "check-mirrors-test")))
  self.commit_time = 1700000000
  self.repo = self.base .. "/mono"
  self.remotes = self.base .. "/remotes"
  assert(util.mkdir(self.repo))
  assert(util.mkdir(self.remotes))
  self:git(self.repo, "init -q -b main")
  self:commit({
    [".github/mirror-template/READ-ONLY.md"] = "mirror of {{package}}\n",
    ["packages/a/one.lua"] = "1\n",
  }, "feat(a): one")
end

function T:tear_down() util.remove_tree(self.base) end

function T:git(dir, args)
  return util.capture(split.env_prefix(ENV, windows) .. "git -c commit.gpgsign=false -C " .. split.q(dir) .. " " .. args .. " 2>&1")
end

function T:commit(files, message)
  for path, data in pairs(files) do
    local full = self.repo .. "/" .. path
    util.mkdir((full:match("^(.*)/[^/]*$")))
    local f = assert(io.open(full, "wb"))
    f:write(data)
    f:close()
  end
  self.commit_time = self.commit_time + 1
  self:git(self.repo, "add -A")
  local env = { GIT_AUTHOR_DATE = self.commit_time .. " +0000", GIT_COMMITTER_DATE = self.commit_time .. " +0000" }
  for k, v in pairs(ENV) do env[k] = v end
  local out, ok = util.capture(split.env_prefix(env, windows) .. "git -c commit.gpgsign=false -C " .. split.q(self.repo) .. " commit -q -m " .. split.q(message) .. " 2>&1")
  assert(ok, out)
end

function T:bare()
  local bare = self.remotes .. "/hecate-a.git"
  assert(util.mkdir(bare))
  self:git(bare, "init -q --bare")
  return bare
end

function T:check(args)
  local all = { "--engine=subtree", "--org=acme", "--remote-base=" .. self.remotes, "--package", "a" }
  for _, a in ipairs(args or {}) do all[#all + 1] = a end
  return task.run({ root = self.repo, args = all })
end

function T:push(args)
  local all = { "--engine=subtree", "--org=acme", "--package", "a", "--push", "--remote-base=" .. self.remotes }
  for _, a in ipairs(args or {}) do all[#all + 1] = a end
  local report = split.run({ root = self.repo, args = all })
  assert(report.ok, table.concat(report.problems, "\n"))
end

function T:test_arguments()
  local o = task.parse_args({ "--package", "a", "--tag=0.1.0-1", "--settings", "--ref", "origin/main" })
  self:assert_equal("a", o.packages[1])
  self:assert_equal("0.1.0-1", o.tags[1])
  self:assert_true(o.settings)
  self:assert_equal("origin/main", o.ref)
  self:assert_nil((task.parse_args({ "--tag", "v1" })))
  self:assert_nil((task.parse_args({ "--wat" })))
  self:assert_nil((task.parse_args({ "--engine=x" })))
end

function T:test_a_missing_mirror_is_reported()
  self:bare()
  local report = self:check()
  self:assert_false(report.ok)
  self:assert_true(report.problems[1]:find("hecate-a has no main", 1, true) ~= nil, report.problems[1])
end

function T:test_a_mirror_equal_to_the_split_passes()
  self:bare()
  self:push()
  local report = self:check()
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_true(report.output:find("equal", 1, true) ~= nil)
end

function T:test_a_mirror_behind_the_monorepo_is_reported()
  self:bare()
  self:push()
  self:commit({ ["packages/a/two.lua"] = "2\n" }, "feat(a): two")
  local report = self:check()
  self:assert_false(report.ok)
  self:assert_true(report.problems[1]:find("expected", 1, true) ~= nil, report.problems[1])
end

function T:test_tags_are_compared_and_a_missing_tag_is_reported()
  self:bare()
  self:git(self.repo, "tag 0.1.0-1")
  self:push()
  local missing = self:check({ "--tag", "0.1.0-1" })
  self:assert_false(missing.ok)
  self:assert_true(missing.problems[1]:find("0.1.0-1", 1, true) ~= nil, missing.problems[1])
  self:push({ "--ref=0.1.0-1" })
  local report = self:check({ "--tag", "0.1.0-1" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
end

function T:test_settings_are_compared_through_the_api()
  self:bare()
  self:push()
  local api = { get = function() return { description = "x", homepage = "", has_issues = true, has_wiki = false, has_projects = false, has_discussions = false, archived = false, topics = {} } end }
  local report = task.run({ root = self.repo, api = api, args = { "--engine=subtree", "--org=acme", "--remote-base=" .. self.remotes, "--package", "a", "--settings" } })
  self:assert_false(report.ok)
  local joined = table.concat(report.problems, "\n")
  self:assert_true(joined:find("has_issues is true", 1, true) ~= nil, joined)
end

return require("hecate.core").finalise(T)
