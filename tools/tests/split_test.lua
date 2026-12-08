---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field
local test = require("hecate.test")
local util = require("lib.util")
local task = require("tasks.split")
local T = test.Case("SplitTest")

local windows = util.is_windows()
local ENV = { GIT_AUTHOR_NAME = "T", GIT_AUTHOR_EMAIL = "t@example.invalid", GIT_COMMITTER_NAME = "T", GIT_COMMITTER_EMAIL = "t@example.invalid" }

local function write(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

local function absolute(path)
  if path:find("^/") or path:find("^%a:") then return path end
  return util.capture(windows and "cd" or "pwd"):gsub("\\", "/") .. "/" .. path
end

-- A scratch directory per test under .hecate/tmp (git-ignored); removed afterwards.
function T:set_up()
  self.base = absolute(assert(util.make_temp_dir(".hecate/tmp", "split-test")))
  self.commit_time = 1700000000
  self.repo = self.base .. "/mono"
  assert(util.mkdir(self.repo))
  self:git(self.repo, "init -q -b main")
end

function T:tear_down() util.remove_tree(self.base) end

--- Runs a git command with fixed identity and dates; returns the trimmed output and success.
function T:git(dir, args, date)
  local env = {}
  for k, v in pairs(ENV) do env[k] = v end
  if date then
    env.GIT_AUTHOR_DATE = date .. " +0000"
    env.GIT_COMMITTER_DATE = date .. " +0000"
  end
  return util.capture(task.env_prefix(env, windows) .. "git -c commit.gpgsign=false -C " .. task.q(dir) .. " " .. args .. " 2>&1")
end

--- Writes files ({ path = content }), commits them one second after the previous commit.
function T:commit(files, message)
  for path, data in pairs(files) do
    local full = self.repo .. "/" .. path
    util.mkdir((full:match("^(.*)/[^/]*$")))
    write(full, data)
  end
  self.commit_time = self.commit_time + 1
  local _, ok = self:git(self.repo, "add -A", self.commit_time)
  assert(ok)
  local out, committed = self:git(self.repo, "commit -q -m " .. task.q(message), self.commit_time)
  assert(committed, out)
end

function T:template()
  return {
    [".github/mirror-template/README.md"] = "about the template\n",
    [".github/mirror-template/READ-ONLY.md"] = "mirror of packages/{{package}} ({{rock}}) in {{org}}\n",
    [".github/mirror-template/.github/workflows/close.yml"] = "name: close {{package}}\n",
  }
end

--- A monorepo with the template, packages a and b, and a history that alternates between them.
function T:history()
  self:commit(self:template(), "chore: template")
  self:commit({ ["packages/a/one.lua"] = "1\n", ["packages/b/one.lua"] = "b1\n" }, "feat(a): one")
  self:commit({ ["packages/b/two.lua"] = "b2\n" }, "feat(b): two")
  self:commit({ ["packages/a/two.lua"] = "2\n" }, "feat(a): two")
end

function T:split(args)
  local all = { "--engine=subtree", "--org=acme" }
  for _, a in ipairs(args or {}) do all[#all + 1] = a end
  return task.run({ root = self.repo, args = all })
end

function T:count(dir, ref) return tonumber((self:git(dir, "rev-list --count " .. task.q(ref)))) end

function T:test_arguments()
  local o = task.parse_args({ "--package", "core", "--package=http", "--ref=0.1.0-1", "--push", "--engine=subtree" })
  self:assert_equal("core", o.packages[1])
  self:assert_equal("http", o.packages[2])
  self:assert_equal("0.1.0-1", o.ref)
  self:assert_true(o.push)
  self:assert_equal("subtree", o.engine)
  local d = task.parse_args({})
  self:assert_equal("HEAD", d.ref)
  self:assert_equal("auto", d.engine)
  self:assert_false(d.push)
  self:assert_equal("hecate-framework", d.org)
  self:assert_nil((task.parse_args({ "--engine=bogus" })))
  self:assert_nil((task.parse_args({ "--nope" })))
  self:assert_nil((task.parse_args({ "--package" })))
end

function T:test_mirror_tag_names()
  self:assert_equal("0.1.0-1", task.tag_name("core", "0.1.0-1"))
  self:assert_equal("0.4.2rc1-1", task.tag_name("actions", "0.4.2rc1-1"))
  self:assert_equal("v18.0.0", task.tag_name("unicode-data", "0.1.0-1", "18.0.0"))
end

function T:test_template_placeholders()
  self:assert_equal("a hecate-a acme", task.substitute("{{package}} {{rock}} {{org}}", "a", "acme"))
end

function T:test_environment_prefix()
  self:assert_equal("A='x y' ", task.env_prefix({ A = "x y" }, false))
  self:assert_equal('set "A=x y"&& ', task.env_prefix({ A = "x y" }, true))
  self:assert_equal("", task.env_prefix({}, false))
end

function T:test_a_package_is_split_with_its_history_and_the_mirror_files()
  self:history()
  local report = self:split({ "--package", "a" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local entry = report.data.packages[1]
  self:assert_equal("a", entry.package)
  self:assert_equal("hecate-a", entry.mirror)
  self:assert_equal("subtree", report.data.engine)
  self:assert_equal("branch", report.data.mode)
  -- two commits of the package, plus the one that adds the mirror files
  self:assert_equal(3, self:count(self.repo, entry.commit))
  self:assert_equal(2, self:count(self.repo, entry.split))
  local files = self:git(self.repo, "ls-tree -r --name-only " .. entry.commit)
  self:assert_equal(".github/workflows/close.yml\nREAD-ONLY.md\none.lua\ntwo.lua", (files:gsub("\r", "")))
  local notice = self:git(self.repo, "show " .. entry.commit .. ":READ-ONLY.md")
  self:assert_equal("mirror of packages/a (hecate-a) in acme", notice)
  local workflow = self:git(self.repo, "show " .. entry.commit .. ":.github/workflows/close.yml")
  self:assert_equal("name: close a", workflow)
  -- the history of the package keeps its own messages
  self:assert_equal("feat(a): two", self:git(self.repo, "log -1 --format=%s " .. entry.split))
end

function T:test_the_split_is_the_same_on_every_run_and_on_a_fresh_clone()
  self:history()
  local first = self:split({ "--package", "a" }).data.packages[1].commit
  local second = self:split({ "--package", "a" }).data.packages[1].commit
  self:assert_equal(first, second)
  local clone = self.base .. "/clone"
  local _, ok = util.capture("git clone -q --no-local " .. task.q(self.repo) .. " " .. task.q(clone))
  self:assert_true(ok)
  local third = task.run({ root = clone, args = { "--engine=subtree", "--org=acme", "--package", "a" } })
  self:assert_true(third.ok, table.concat(third.problems, "\n"))
  self:assert_equal(first, third.data.packages[1].commit)
end

function T:test_a_commit_that_does_not_touch_the_package_does_not_change_its_split()
  self:history()
  local before = self:split({ "--package", "a" }).data.packages[1].commit
  self:commit({ ["packages/b/three.lua"] = "b3\n" }, "feat(b): three")
  local after = self:split({ "--package", "a" }).data.packages[1].commit
  self:assert_equal(before, after)
end

function T:test_every_package_is_split_by_default_and_the_split_is_kept_in_a_local_reference()
  self:history()
  local report = self:split()
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal(2, #report.data.packages)
  self:assert_equal("a", report.data.packages[1].package)
  self:assert_equal("b", report.data.packages[2].package)
  local sha = self:git(self.repo, "rev-parse refs/hecate/mirrors/b/heads/main")
  self:assert_equal(report.data.packages[2].commit, sha)
end

function T:test_the_meta_rock_is_not_split_because_it_has_no_mirror()
  self:history()
  self:commit({ ["packages/hecate/one.lua"] = "m\n" }, "feat(hecate): meta")
  local all = self:split()
  self:assert_true(all.ok, table.concat(all.problems, "\n"))
  self:assert_equal(2, #all.data.packages)
  self:assert_true(all.output:find("hecate", 1, true) ~= nil and all.output:find("no mirror", 1, true) ~= nil)
  local named = self:split({ "--package", "hecate", "--package", "a" })
  self:assert_true(named.ok, table.concat(named.problems, "\n"))
  self:assert_equal(1, #named.data.packages)
  self:assert_equal("a", named.data.packages[1].package)
  local only = self:split({ "--package", "hecate" })
  self:assert_true(only.ok)
  self:assert_equal(0, #only.data.packages)
end

function T:test_a_release_tag_names_the_tag_of_every_mirror()
  self:history()
  self:git(self.repo, "tag 0.1.0-1")
  self:commit({ ["packages/a/three.lua"] = "3\n" }, "feat(a): three")
  local report = self:split({ "--ref=0.1.0-1" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal("tag", report.data.mode)
  for _, entry in ipairs(report.data.packages) do self:assert_equal("0.1.0-1", entry.tag) end
  -- the split is of the tagged commit, not of HEAD
  local files = self:git(self.repo, "ls-tree -r --name-only " .. report.data.packages[1].commit)
  self:assert_nil(files:find("three.lua", 1, true))
  self:assert_equal(report.data.packages[1].commit, self:git(self.repo, "rev-parse refs/hecate/mirrors/a/tags/0.1.0-1"))
end

function T:test_the_unicode_data_mirror_is_tagged_with_the_unicode_version()
  self:commit(self:template(), "chore: template")
  self:commit({
    ["packages/unicode-data/tests/external.lua"] = 'return { { name = "UnicodeData.txt", url = "https://www.unicode.org/Public/18.0.0/ucd/UnicodeData.txt" } }\n',
    ["packages/a/one.lua"] = "1\n",
  }, "feat: first")
  self:git(self.repo, "tag 0.2.0-1")
  local report = self:split({ "--ref=0.2.0-1" })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local tags = {}
  for _, entry in ipairs(report.data.packages) do tags[entry.package] = entry.tag end
  self:assert_equal("0.2.0-1", tags.a)
  self:assert_equal("v18.0.0", tags["unicode-data"])
end

function T:test_nothing_leaves_the_machine_without_push()
  self:history()
  local remotes = self.base .. "/remotes"
  local bare = remotes .. "/hecate-a.git"
  assert(util.mkdir(bare))
  self:git(bare, "init -q --bare")
  local report = self:split({ "--package", "a", "--remote-base=" .. remotes })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_false(report.data.packages[1].pushed)
  self:assert_equal("", (self:git(bare, "for-each-ref")))
end

function T:test_push_updates_the_branch_and_tags_of_the_mirror_and_is_idempotent()
  self:history()
  self:git(self.repo, "tag 0.1.0-1")
  local remotes = self.base .. "/remotes"
  local bare = remotes .. "/hecate-a.git"
  assert(util.mkdir(bare))
  self:git(bare, "init -q --bare")
  local branch = self:split({ "--package", "a", "--push", "--remote-base=" .. remotes })
  self:assert_true(branch.ok, table.concat(branch.problems, "\n"))
  self:assert_true(branch.data.packages[1].pushed)
  self:assert_equal(branch.data.packages[1].commit, self:git(bare, "rev-parse refs/heads/main"))
  local tagged = self:split({ "--package", "a", "--ref=0.1.0-1", "--push", "--remote-base=" .. remotes })
  self:assert_true(tagged.ok, table.concat(tagged.problems, "\n"))
  self:assert_equal(tagged.data.packages[1].commit, self:git(bare, "rev-parse refs/tags/0.1.0-1"))
  local again = self:split({ "--package", "a", "--ref=0.1.0-1", "--push", "--remote-base=" .. remotes })
  self:assert_true(again.ok, table.concat(again.problems, "\n"))
  self:assert_false(again.data.packages[1].pushed)
  self:assert_equal("up-to-date", again.data.packages[1].status)
end

function T:test_a_tag_that_exists_elsewhere_in_the_mirror_is_never_moved()
  self:history()
  self:git(self.repo, "tag 0.1.0-1")
  local remotes = self.base .. "/remotes"
  local bare = remotes .. "/hecate-a.git"
  assert(util.mkdir(bare))
  self:git(bare, "init -q --bare")
  self:assert_true(self:split({ "--package", "a", "--ref=0.1.0-1", "--push", "--remote-base=" .. remotes }).ok)
  self:commit({ ["packages/a/three.lua"] = "3\n" }, "feat(a): three")
  self:git(self.repo, "tag -f 0.1.0-1")
  local report = self:split({ "--package", "a", "--ref=0.1.0-1", "--push", "--remote-base=" .. remotes })
  self:assert_false(report.ok)
  self:assert_true(report.problems[1]:find("0.1.0-1", 1, true) ~= nil)
end

function T:test_unknown_package_ref_and_shallow_clone_are_reported()
  self:history()
  local missing = self:split({ "--package", "zzz" })
  self:assert_false(missing.ok)
  self:assert_true(missing.problems[1]:find("zzz", 1, true) ~= nil)
  local ref = self:split({ "--ref=nope" })
  self:assert_false(ref.ok)
  local shallow = self.base .. "/shallow"
  local url = "file://" .. (windows and "/" or "") .. self.repo
  local _, ok = util.capture("git clone -q --depth 1 " .. task.q(url) .. " " .. task.q(shallow))
  self:assert_true(ok)
  local report = task.run({ root = shallow, args = { "--engine=subtree" } })
  self:assert_false(report.ok)
  self:assert_true(report.problems[1]:find("shallow", 1, true) ~= nil)
end

function T:test_the_report_is_serialisable()
  self:history()
  local report = self:split({ "--package", "a" })
  self:assert_true(util.json(report.data):find('"engine":"subtree"', 1, true) ~= nil)
end

-- GitHub shows the avatar of the account whose noreply address is the author email: the mirror tip is authored as the
-- `hecate-mirrors` GitHub App (bot user id 364794788), so that its icon appears next to the commit.
function T:test_the_mirror_commit_is_authored_as_the_mirror_app()
  self:assert_equal("hecate-mirrors[bot]", task.MIRROR_IDENTITY.name)
  self:assert_equal("364794788+hecate-mirrors[bot]@users.noreply.github.com", task.MIRROR_IDENTITY.email)
end

return require("hecate.core").finalise(T)
