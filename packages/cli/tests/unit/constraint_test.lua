local test = require("hecate.test")
local core = require("hecate.core")
local constraint = require("hecate.cli.constraint")
local T = test.Case("CliConstraintTest")

function T:test_ordering_of_versions()
  local order = constraint.compare
  self:assert_equal(-1, order("0.9", "0.10"))
  self:assert_equal(-1, order("1.2.3", "1.10"))
  self:assert_equal(1, order("2.0", "1.99.99"))
  self:assert_equal(0, order("1.0", "1.0-3"))      -- a missing revision matches any revision
  self:assert_equal(-1, order("1.0-1", "1.0-2"))
  self:assert_equal(1, order("1.0-2", "1.0-1"))
  self:assert_equal(-1, order("1.0rc1", "1.0"))    -- pre-releases come before the release
  self:assert_equal(-1, order("1.0alpha", "1.0beta"))
  self:assert_equal(-1, order("1.0beta", "1.0rc1"))
  self:assert_equal(1, order("scm-1", "99.0"))     -- development versions come after every release
  self:assert_equal(1, order("dev-1", "scm-1"))
end

function T:test_pessimistic_operator()
  local function ok(version, text) return constraint.satisfies(version, text) end
  self:assert_true(ok("0.3.5-1", "~> 0.3"))
  self:assert_true(ok("0.3-1", "~> 0.3"))
  self:assert_false(ok("0.4.0-1", "~> 0.3"))
  self:assert_false(ok("0.2.9-1", "~> 0.3"))
  -- `~>` is a prefix match on the components, not the "at least, below the next" of other ecosystems.
  self:assert_true(ok("1.2.3.4", "~> 1.2.3"))
  self:assert_false(ok("1.2.9", "~> 1.2.3"))
  self:assert_false(ok("1.2.2", "~> 1.2.3"))
  self:assert_true(ok("2.7", "~> 2"))
end

function T:test_comparison_operators_and_lists()
  local function ok(version, text) return constraint.satisfies(version, text) end
  self:assert_true(ok("1.5", ">= 1.0, < 2.0"))
  self:assert_false(ok("2.0", ">= 1.0, < 2.0"))
  self:assert_true(ok("1.0", "1.0"))               -- no operator: an exact version
  self:assert_true(ok("1.0-4", "== 1.0"))
  self:assert_false(ok("1.0-4", "== 1.0-3"))
  self:assert_true(ok("1.1", "~= 1.0"))
  self:assert_true(ok("1.1", "!= 1.0"))
  self:assert_true(ok("1.0", "<= 1.0"))
  self:assert_false(ok("1.0", "> 1.0"))
  self:assert_true(ok("anything", ""))             -- no constraint: every version
end

function T:test_the_corners_of_luarocks_are_kept()
  -- Components are compared by position: 1.0 and 1.0.0 have different lengths, so they are not equal.
  self:assert_false(constraint.satisfies("1.0.0", "== 1.0"))
  self:assert_true(constraint.satisfies("1.0.0", ">= 1.0"))
end

function T:test_malformed_constraints_are_argument_errors_that_say_what_to_write()
  local function bad(text, fragment)
    local err = self:assert_error(function() constraint.parse(text) end)
    self:assert_true(core.is_instance_of(err, core.ArgumentError), tostring(err))
    self:assert_true(tostring((err --[[@as hecate.core.Error]]).message):find(fragment, 1, true) ~= nil)
  end
  bad("=> 1.0", "unknown constraint operator '=>'")
  bad("~~ 1.0", "unknown constraint operator")
  bad("~> ", "cannot read a version constraint")
  bad(">>", "cannot read a version constraint")
end

function T:test_more_malformed_constraints_are_rejected()
  local function bad(text)
    local err = self:assert_error(function() constraint.parse(text) end)
    self:assert_true(core.is_instance_of(err, core.ArgumentError), text .. ": " .. tostring(err))
  end
  for _, text in ipairs({ "!!1.0", "<>1.0", "===1.0", "~>>1.0", "> =1.0", "@", "~> 1.0, ??", ">= 1.0; < 2.0", "\0", "'1.0'" }) do bad(text) end
end

function T:test_a_constraint_never_hangs_or_crashes_on_odd_text()
  for _, text in ipairs({ "", " ", ",", ", ,", ">= 1.0,", ",>= 1.0", string.rep("1.", 500), string.rep(">= 1 ", 200), "1.0\n", "1\t.0" }) do
    local ok, result = pcall(constraint.parse, text)
    self:assert_true(ok or core.is_instance_of(result, core.ArgumentError), text .. ": " .. tostring(result))
  end
  self:assert_equal(0, #constraint.parse(""))
  self:assert_true(constraint.satisfies("1.0", ""))
end

--- A fixed, varied sample of versions (no randomness: the properties must be reproducible).
local SAMPLE = { "0.1", "0.9", "0.10", "1.0", "1.0-1", "1.0-2", "1.0rc1", "1.0beta", "1.0alpha", "1.2.3", "1.2.3.4", "1.10", "2.0", "99.0", "scm-1", "dev-1", "1.0.0", "1" }

function T:test_the_order_of_versions_is_antisymmetric_and_transitive()
  local order = constraint.compare
  for _, a in ipairs(SAMPLE) do
    self:assert_equal(0, order(a, a), a)
    for _, b in ipairs(SAMPLE) do
      self:assert_equal(-order(b, a), order(a, b), a .. " " .. b)
      for _, c in ipairs(SAMPLE) do
        if order(a, b) <= 0 and order(b, c) <= 0 and not (order(a, b) == 0 and order(b, c) == 0) then
          self:assert_true(order(a, c) <= 0, a .. " " .. b .. " " .. c)
        end
      end
    end
  end
end

function T:test_comparison_operators_partition_the_versions()
  for _, a in ipairs(SAMPLE) do
    for _, b in ipairs(SAMPLE) do
      local lt, eq, gt = constraint.satisfies(a, "< " .. b), constraint.satisfies(a, "== " .. b), constraint.satisfies(a, "> " .. b)
      if constraint.compare(a, b) == 0 and not eq then
        -- LuaRocks compares the length of the component lists for `==` ("1.0" is not "1.0.0"), but neither is before the other.
        self:assert_false(lt or gt, a .. " vs " .. b)
      else
        self:assert_equal(1, (lt and 1 or 0) + (eq and 1 or 0) + (gt and 1 or 0), a .. " vs " .. b)
      end
      self:assert_equal(not eq, constraint.satisfies(a, "~= " .. b))
      if not (constraint.compare(a, b) == 0 and not eq) then
        self:assert_equal(lt or eq, constraint.satisfies(a, "<= " .. b))
        self:assert_equal(gt or eq, constraint.satisfies(a, ">= " .. b))
      end
    end
  end
end

function T:test_agrees_with_luarocks_when_it_is_installed()
  local ok, vers = pcall(require, "luarocks.core.vers")
  if not ok then return end
  local samples = { "0.9", "0.10", "1.0", "1.0-1", "1.0-2", "1.0.0", "1.2.3", "1.10", "2.0rc1", "2.0", "scm-1", "dev-1", "1.0beta2", "3", "3.0-1" }
  for _, a in ipairs(samples) do
    for _, b in ipairs(samples) do
      local expected = vers.compare_versions(a, b) and 1 or (vers.compare_versions(b, a) and -1 or 0)
      self:assert_equal(expected, constraint.compare(a, b), a .. " vs " .. b)
    end
  end
  for _, text in ipairs({ "~> 0.3", ">= 1.0, < 2.0", "== 1.0", "~= 1.0", "> 1.0-1", "<= 2.0rc1" }) do
    local parsed = {}
    for _, c in ipairs(constraint.parse(text)) do parsed[#parsed + 1] = { op = c.op, version = vers.parse_version(c.text) } end
    for _, version in ipairs(samples) do
      self:assert_equal(vers.match_constraints(vers.parse_version(version), parsed), constraint.satisfies(version, text), version .. " " .. text)
    end
  end
end

return require("hecate.core").finalise(T)
