local test = require("hecate.test")
local lint = require("lib.lint")
local T = test.Case("LintTest")

local function check(source) return lint.check_source(source, "fixture") end

function T:test_clean_chunk() self:assert_equal(0, #check("global <const> print\nprint(1)\n")) end
function T:test_missing_global_declaration() self:assert_equal(1, #check("local a = 1\n")) end
function T:test_global_write_rejected() self:assert_equal(1, #check("global <const> print\nb = 2\n")) end
function T:test_syntax_error() self:assert_equal(1, #check("global <const> print\nprint(\n")) end
local HEAD = "global <const> error, pcall\nlocal M = {}\n"

function T:test_public_function_returning_a_message_pair_is_refused()
  self:assert_equal(1, #check(HEAD .. 'function M.parse(text)\n  if not text then return nil, "no text" end\n  return text\nend\nreturn M\n'))
  self:assert_equal(1, #check(HEAD .. "function M.parse(text)\n  local value, reason = text\n  if not value then\n    return nil, reason\n  end\n  return value\nend\nreturn M\n"))
end

function T:test_private_local_anonymous_and_marked_functions_may_keep_the_pair()
  self:assert_equal(0, #check(HEAD .. 'function M._parse(text)\n  return nil, "no text"\nend\nreturn M\n'))
  self:assert_equal(0, #check(HEAD .. 'local function read(text)\n  return nil, "no text"\nend\nreturn M\n'))
  self:assert_equal(0, #check(HEAD .. 'function M.a()\n  return pcall(function()\n    return nil, "x"\n  end)\nend\nreturn M\n'))
  self:assert_equal(0, #check(HEAD .. 'function M.parse(text)\n  return nil, "no text" -- lint: allow-nil-message (reason)\nend\nreturn M\n'))
  self:assert_equal(0, #lint.check_nil_message('function M.parse()\n  return nil, "x"\nend\n', "packages/x/src/hecate/x/internal/y.lua"))
end

function T:test_expected_absence_is_not_a_message_pair()
  self:assert_equal(0, #check(HEAD .. "function M.find(name)\n  return nil\nend\nfunction M.pair(name)\n  return nil, nil\nend\nreturn M\n"))
  self:assert_equal(0, #check(HEAD .. "function M.neighbours(i)\n  return nil, error.count\nend\nreturn M\n"))
end
return require("hecate.core").finalise(T)
