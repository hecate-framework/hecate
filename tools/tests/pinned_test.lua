local test = require("hecate.test")
local pinned = require("lib.pinned")
local T = test.Case("PinnedTest")

local SHA = string.rep("a1", 20)

function T:test_the_pin_is_the_first_line_that_is_not_a_comment()
  self:assert_equal(SHA, pinned.parse("# the build of hecate.test the suite also runs under\n\n" .. SHA .. "  # why\n"))
  self:assert_equal(SHA, pinned.parse(SHA))
end

function T:test_a_missing_or_malformed_pin_is_refused_with_the_reason()
  local sha, reason = pinned.parse("# only a comment\n")
  self:assert_nil(sha)
  self:assert_match("no commit", reason or "")
  for _, bad in ipairs({ "v0.1.0", "abc123", string.rep("g", 40), SHA .. "0", "main" }) do
    local value, why = pinned.parse(bad)
    self:assert_nil(value)
    self:assert_match("40 hexadecimal", why or "")
  end
end

function T:test_the_packages_of_the_run_leave_out_test_and_everything_that_is_not_a_package()
  local selected = pinned.packages({ "core", "test", "tools", "cli", "examples/hello", "test" }, { "core", "test", "cli", "doc" })
  self:assert_equal({ "core", "cli" }, selected)
  -- no argument: every package but `test`
  self:assert_equal({ "core", "cli", "doc" }, pinned.packages({}, { "core", "test", "cli", "doc" }))
end

return require("hecate.core").finalise(T)
