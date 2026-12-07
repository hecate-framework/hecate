local test = require("hecate.test")
local core = require("hecate.core")
local lockfile = require("hecate.cli.lockfile")
local T = test.Case("CliLockfileTest")

local SHA = string.rep("ab", 32)

local function rock(overrides)
  local value = { version = "0.1.0-1", source = "https://luarocks.org/hecate-core-0.1.0-1.src.rock", sha256 = SHA, checksum_of = "files",
    dependencies = {}, development = false, native = false }
  for k, v in pairs(overrides or {}) do value[k] = v end
  return value
end

local function sample()
  return {
    format = 1, lua = "5.5.1", luarocks = "3.13.0",
    rocks = {
      ["hecate-kernel"] = rock({ version = "0.1.4-1", dependencies = { "hecate-core", "luv" } }),
      ["hecate-core"] = rock(),
      luv = rock({ native = true, version = "1.52.0-1" }),
      ["hecate-test"] = rock({ version = "0.1.0-1", development = true, dependencies = { "hecate-core" } }),
    },
  }
end

local function rejects(self, run, fragment)
  local err = self:assert_error(run)
  self:assert_true(core.is_instance_of(err, core.ConfigurationError), tostring(err))
  local message = (err --[[@as hecate.core.Error]]).message
  self:assert_true(message:find(fragment, 1, true) ~= nil, message)
end

function T:test_serialization_is_sorted_and_round_trips()
  local text = lockfile.serialize(sample())
  self:assert_true(text:find('["hecate-core"] = {', 1, true) < text:find('["hecate-kernel"] = {', 1, true))
  self:assert_true(text:find("luv = {", 1, true) ~= nil)
  self:assert_true(text:find('dependencies = { "hecate-core", "luv" },', 1, true) ~= nil)
  self:assert_equal(text, lockfile.serialize(lockfile.parse(text)))
  self:assert_equal(text, lockfile.serialize(sample()))
end

function T:test_the_same_content_gives_the_same_bytes_whatever_the_order_of_dependencies()
  local a, b = sample(), sample()
  b.rocks["hecate-kernel"].dependencies = { "luv", "hecate-core" }
  self:assert_equal(lockfile.serialize(a), lockfile.serialize(b))
end

function T:test_schema_violations_name_their_pointer()
  local bad = sample()
  bad.rocks.luv.sha256 = "xyz"
  bad.extra = true
  bad.format = 2
  local err = self:assert_error(function() lockfile.validate(bad) end)
  local message = (err --[[@as hecate.core.Error]]).message
  self:assert_true(message:find("/rocks/luv/sha256", 1, true) ~= nil, message)
  self:assert_true(message:find("/format", 1, true) ~= nil, message)
  self:assert_true(message:find("extra", 1, true) ~= nil, message)
end

function T:test_uppercase_checksums_and_dangling_edges_are_refused()
  local kind = sample()
  kind.rocks.luv.checksum_of = "md5"
  rejects(self, function() lockfile.validate(kind) end, "/rocks/luv/checksum_of")
  local upper = sample()
  upper.rocks.luv.sha256 = string.rep("AB", 32)
  rejects(self, function() lockfile.validate(upper) end, "lowercase")
  local dangling = sample()
  dangling.rocks.luv.dependencies = { "ghost" }
  rejects(self, function() lockfile.validate(dangling) end, "'ghost' is not in the lockfile")
end

function T:test_parse_runs_in_an_empty_environment()
  rejects(self, function() lockfile.parse('return { format = require("x") }') end, "require")
  rejects(self, function() lockfile.parse("return {") end, "hecate.lock")
  rejects(self, function() lockfile.parse("return 3") end, "must return a table")
end

function T:test_special_characters_in_strings_are_escaped()
  local lock = sample()
  lock.rocks.luv.source = 'https://x.test/a"b\\c'
  local back = lockfile.parse(lockfile.serialize(lock))
  self:assert_equal(lock.rocks.luv.source, back.rocks.luv.source)
end

function T:test_outdated_detects_what_install_frozen_must_refuse()
  local manifest = { name = "app", dependencies = { ["hecate-kernel"] = "~> 0.1" }, development_dependencies = { ["hecate-test"] = "~> 0.1" } }
  self:assert_equal(0, #lockfile.outdated(sample(), manifest))

  local missing = sample()
  missing.rocks["hecate-test"] = nil
  local problems = lockfile.outdated(missing, manifest)
  self:assert_equal(1, #problems)
  self:assert_true(problems[1]:find("run `hecate install`", 1, true) ~= nil)

  local orphan = sample()
  orphan.rocks.stray = rock()
  self:assert_true(lockfile.outdated(orphan, manifest)[1]:find("'stray'", 1, true) ~= nil)

  local wrong_flag = sample()
  wrong_flag.rocks["hecate-core"].development = true
  self:assert_true(lockfile.outdated(wrong_flag, manifest)[1]:find("needed at run time", 1, true) ~= nil)

  local stale = sample()
  stale.rocks["hecate-kernel"].version = "0.2.0-1"
  local stale_problems = lockfile.outdated(stale, manifest)
  self:assert_equal(1, #stale_problems)
  self:assert_true(stale_problems[1]:find("locked at 0.2.0-1", 1, true) ~= nil, stale_problems[1])
  self:assert_true(stale_problems[1]:find("'~> 0.1'", 1, true) ~= nil)

  local not_dev = sample()
  not_dev.rocks["hecate-test"].development = false
  self:assert_true(lockfile.outdated(not_dev, manifest)[1]:find("only needed for development", 1, true) ~= nil)
end

function T:test_untrusted_text_in_names_versions_and_sources_is_refused()
  for _, name in ipairs({ "Bad Name", "a\nb", "../etc", "-x", "a;rm" }) do
    local lock = sample()
    lock.rocks[name] = rock()
    rejects(self, function() lockfile.validate(lock) end, "invalid lockfile")
  end
  for _, version in ipairs({ "1.0\n", "1.0 -1", "$(x)", "1.0\0" }) do
    local lock = sample()
    lock.rocks["hecate-core"].version = version
    rejects(self, function() lockfile.validate(lock) end, "invalid lockfile")
  end
  for _, source in ipairs({ "https://x/\nrm -rf", "a\0b", "https://x/\27[31m" }) do
    local lock = sample()
    lock.rocks["hecate-core"].source = source
    rejects(self, function() lockfile.validate(lock) end, "invalid lockfile")
  end
end

--- A small deterministic generator (a linear congruential sequence): the same locks on every run and platform.
local function sequence(seed)
  local state = seed
  return function(n) state = (state * 1103515245 + 12345) % 2147483648; return state % n + 1 end
end

function T:test_generated_locks_round_trip_and_serialise_identically()
  local words = { "core", "kernel", "luv", "http-x", "a.b", "z_9", "A1", "lua-cjson" }
  for seed = 1, 60 do
    local pick = sequence(seed)
    local lock = { format = 1, lua = "5.5." .. pick(9), luarocks = "3." .. pick(20) .. ".0", rocks = {} }
    local names = {}
    for index = 1, pick(6) do
      local name = words[pick(#words)] .. "-" .. index
      names[#names + 1] = name
      local dependencies = {}
      for earlier = 1, index - 1 do
        if pick(2) == 1 then dependencies[#dependencies + 1] = names[earlier] end
      end
      lock.rocks[name] = rock({ version = pick(9) .. "." .. pick(9) .. "-" .. pick(3), dependencies = dependencies,
        development = pick(2) == 1, native = pick(2) == 1, checksum_of = pick(2) == 1 and "files" or "rockspec",
        sha256 = string.rep(("0123456789abcdef"):sub(pick(16), pick(16)) == "" and "a" or "b", 64) })
    end
    local text = lockfile.serialize(lock)
    local back = lockfile.parse(text)
    self:assert_equal(text, lockfile.serialize(back), "seed " .. seed)
    for name, value in pairs(lock.rocks) do
      self:assert_equal(value.version, back.rocks[name].version, "seed " .. seed)
      self:assert_equal(#value.dependencies, #back.rocks[name].dependencies, "seed " .. seed)
    end
  end
end

function T:test_the_portable_files_checksum_is_accepted_and_an_unknown_kind_is_not()
  local lock = sample()
  lock.rocks.luv.checksum_of = "portable_files"
  self:assert_equal("portable_files", lockfile.parse(lockfile.serialize(lock)).rocks.luv.checksum_of)
  lock.rocks.luv.checksum_of = "everything"
  rejects(self, function() lockfile.validate(lock) end, "invalid lockfile")
end

function T:test_a_control_character_of_the_lock_never_reaches_the_message()
  local function message_of(lock)
    local err = self:assert_error(function() lockfile.validate(lock) end)
    return tostring((err --[[@as hecate.core.Error]].message))
  end
  local by_key = sample()
  by_key.rocks["a\27[31mX"] = rock()
  local by_dependency = sample()
  by_dependency.rocks["hecate-core"].dependencies = { "b\27[2J" }
  local by_missing = sample()
  by_missing.rocks["hecate-core"].dependencies = { "ghost\27]0;x\7" }
  -- The key is part of the pointer of another violation of the same rock: `/rocks/<key>/version`.
  local key_in_pointer = sample()
  key_in_pointer.rocks["a\27[31mX"] = rock({ version = "bad version" })
  local dependency_of_odd_key = sample()
  dependency_of_odd_key.rocks["hecate-core"].dependencies = { "b\27[2J", "b\27[2J" }
  for _, lock in ipairs({ by_key, by_dependency, by_missing, key_in_pointer, dependency_of_odd_key }) do
    local message = message_of(lock)
    local flat = message:gsub("\n", " ")
    self:assert_nil(flat:find("%c"), "a control character in: " .. flat:gsub("%c", "?"))
  end
end

return require("hecate.core").finalise(T)
