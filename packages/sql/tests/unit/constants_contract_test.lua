-- The contract of the inline `constant` nodes of a definition (roadmap `sql`, owner decisions of 2026-12-20, OQ-176/OQ-177):
-- the only place where a value becomes text. A golden test of hostile strings per dialect, numbers independent of the locale,
-- booleans per dialect, and `??` of a raw default or check.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local sql = require("hecate.sql")
local T = test.Case("SqlConstantsContractTest")

local types = query.definition.types

--- The text of `DEFAULT <constant>` for a dialect: what follows `DEFAULT ` up to the closing parenthesis of the table.
local function default_text(dialect, value)
  local text = sql.dialect.translate({ dialect = dialect, version = "99.0.0" },
    query.definition.create_relation("t", query.definition.attribute_definition("a", types.integer, { default = value })))[1].text
  return (text:match("DEFAULT (.*)%)$"))
end

local STRINGS = {
  "it's",
  "'; DROP TABLE t; --",
  "\\'; DROP TABLE t; --",
  "a\\b",
  "\\",
  "''",
  "line\ntwo\r\nthree\26",
  "é€😀",
}

-- The golden text of each hostile string, per dialect (the column is `integer` so that no wrapping parenthesis of a text
-- default gets in the way). PostgreSQL writes an escape string (`E'...'`) as soon as a backslash occurs, whatever
-- `standard_conforming_strings` says; MySQL and MariaDB double the backslash and write `\Z` for Control-Z; SQLite keeps the
-- backslash; SQL Server writes a Unicode literal and keeps it.
local GOLDEN = {
  postgresql = {
    "'it''s'", "'''; DROP TABLE t; --'", "E'\\\\''; DROP TABLE t; --'", "E'a\\\\b'", "E'\\\\'", "''''''",
    "'line\ntwo\r\nthree\26'", "'é€😀'",
  },
  mysql = {
    "'it''s'", "'''; DROP TABLE t; --'", "'\\\\''; DROP TABLE t; --'", "'a\\\\b'", "'\\\\'", "''''''",
    "'line\\ntwo\\r\\nthree\\Z'", "'é€😀'",
  },
  sqlite = {
    "'it''s'", "'''; DROP TABLE t; --'", "'\\''; DROP TABLE t; --'", "'a\\b'", "'\\'", "''''''",
    "'line\ntwo\r\nthree\26'", "'é€😀'",
  },
  sqlserver = {
    "N'it''s'", "N'''; DROP TABLE t; --'", "N'\\''; DROP TABLE t; --'", "N'a\\b'", "N'\\'", "N''''''",
    "N'line\ntwo\r\nthree\26'", "N'é€😀'",
  },
}
GOLDEN.mariadb = GOLDEN.mysql

local DIALECTS = { "postgresql", "mysql", "mariadb", "sqlite", "sqlserver" }

for _, dialect in ipairs(DIALECTS) do
  T["test_" .. dialect .. "_hostile_strings_are_written_as_golden"] = function(self)
    for index, value in ipairs(STRINGS) do
      local text = default_text(dialect, value)
      -- MySQL and MariaDB parenthesise the default of a non-integer-looking constant only for text columns: here it is bare.
      self:assert_equal(GOLDEN[dialect][index], text, ("%s, string %d"):format(dialect, index))
    end
  end

  T["test_" .. dialect .. "_a_string_with_NUL_is_refused"] = function(self)
    local err = self:assert_error(function() default_text(dialect, "a\0b") end)
    self:assert_true(core.is_instance_of(err, query.InvalidExpressionError) or core.is_instance_of(err, sql.TranslationError),
      tostring(err))
    self:assert_true(err.context.reason == "invalid_text" or err.context.reason == "invalid_constant", tostring(err.context.reason))
  end
end

local BOOLEANS = {
  postgresql = { "TRUE", "FALSE" }, mysql = { "TRUE", "FALSE" }, mariadb = { "TRUE", "FALSE" },
  sqlite = { "1", "0" }, sqlserver = { "1", "0" },
}

function T:test_booleans_are_written_per_dialect()
  for _, dialect in ipairs(DIALECTS) do
    self:assert_equal(BOOLEANS[dialect][1], default_text(dialect, true), dialect)
    self:assert_equal(BOOLEANS[dialect][2], default_text(dialect, false), dialect)
  end
end

--- Runs `fn` under a locale whose decimal separator is a comma, when the system has one, and restores the locale.
local function with_comma_locale(fn)
  local saved = os.setlocale(nil, "all")
  local active
  for _, name in ipairs({ "de_DE.UTF-8", "fr_FR.UTF-8", "de_DE.utf8", "fr_FR.utf8", "de_DE", "fr_FR" }) do
    if os.setlocale(name, "numeric") then active = name break end
  end
  local ok, err = pcall(fn, active)
  os.setlocale(saved, "all")
  if not ok then error(err, 0) end
  return active
end

local NUMBERS = {
  { 5, "5" }, { -5, "(-5)" }, { 0.5, "0.5" }, { -0.5, "(-0.5)" }, { 0.1, "0.10000000000000001" }, { 1e100, "1e+100" },
  { 2 ^ 53, "9007199254740992" }, { math.maxinteger, "9223372036854775807" }, { math.mininteger, "(-9223372036854775808)" },
}

function T:test_numbers_are_written_with_a_point_whatever_the_locale()
  local function check()
    for _, dialect in ipairs(DIALECTS) do
      for _, row in ipairs(NUMBERS) do
        self:assert_equal(row[2], default_text(dialect, row[1]), ("%s, %s"):format(dialect, tostring(row[1])))
      end
    end
  end
  check()
  with_comma_locale(check) -- when the system has no such locale this is the same check again
end

function T:test_a_number_that_is_not_finite_is_refused()
  for _, dialect in ipairs(DIALECTS) do
    for _, value in ipairs({ math.huge, -math.huge }) do
      self:assert_error(function() default_text(dialect, value) end)
    end
  end
end

function T:test_double_question_marks_of_a_raw_default_or_check_are_a_literal_question_mark()
  for _, dialect in ipairs(DIALECTS) do
    local text = sql.dialect.translate({ dialect = dialect, version = "99.0.0" },
      query.definition.create_relation("t",
        query.definition.attribute_definition("a", types.text, { default = query.raw("a ?? b") }),
        query.definition.check(query.raw("x ?? y"))))[1].text
    self:assert_true(text:find("(a ? b)", 1, true) ~= nil, dialect .. ": " .. text)
    self:assert_true(text:find("CHECK (x ? y)", 1, true) ~= nil, dialect .. ": " .. text)
    self:assert_true(not text:find("??", 1, true), dialect)
  end
end

function T:test_a_raw_default_with_a_placeholder_is_refused()
  for _, dialect in ipairs(DIALECTS) do
    self:assert_error(function()
      sql.dialect.translate({ dialect = dialect, version = "99.0.0" }, query.definition.create_relation("t",
        query.definition.attribute_definition("a", types.text, { default = query.raw("a ? b") })))
    end)
  end
end

return T
