---@diagnostic disable: param-type-mismatch
local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local T = test.Case("SqlPlaceholdersTest")

function T:test_positional_to_dollar_style_numbers_in_order()
  local text, order = sql.translate_placeholders("select * from t where a = ? and b = ?", "dollar")
  self:assert_equal("select * from t where a = $1 and b = $2", text)
  self:assert_equal({ 1, 2 }, order)
end

function T:test_positional_to_question_style_is_unchanged()
  local text, order = sql.translate_placeholders("select ?, ?, ?", "question")
  self:assert_equal("select ?, ?, ?", text)
  self:assert_equal({ 1, 2, 3 }, order)
end

function T:test_a_doubled_question_mark_is_a_literal_question_mark()
  local text, order = sql.translate_placeholders("select * from t where data ?? 'k' and a = ?", "dollar")
  self:assert_equal("select * from t where data ? 'k' and a = $1", text)
  self:assert_equal({ 1 }, order)
  -- a lone `?` before `|` is still a placeholder; the JSONB operator is written `??|`
  local jsonb = sql.translate_placeholders("data ??| ? and ??? ", "dollar")
  self:assert_equal("data ?| $1 and ?$2 ", jsonb)
end

function T:test_a_dollar_number_in_the_input_is_plain_text()
  local text, order = sql.translate_placeholders("select $1, $2", "dollar")
  self:assert_equal("select $1, $2", text)
  self:assert_equal({}, order)
  local kept, none = sql.translate_placeholders("select $1, $2", "question")
  self:assert_equal("select $1, $2", kept)
  self:assert_equal({}, none)
end

function T:test_named_to_dollar_style_numbers_in_first_use_order()
  local text, order = sql.translate_placeholders("a = :x and b = :y and c = :x", "dollar")
  self:assert_equal("a = $1 and b = $2 and c = $1", text)
  self:assert_equal({ "x", "y" }, order)
end

function T:test_named_to_question_style()
  local text, order = sql.translate_placeholders("a = :x and b = :y and c = :x", "question")
  self:assert_equal("a = ? and b = ? and c = ?", text)
  self:assert_equal({ "x", "y", "x" }, order)
end

function T:test_literals_comments_identifiers_and_casts_are_left_alone()
  local sql_text = [[select ':a', "col:b", '$1', '?', 'it''s :c', x::int, $$ :d ? $$, y -- :e ?
/* :f ? */ from t where z = :g]]
  local text, order = sql.translate_placeholders(sql_text, "question")
  self:assert_equal([[select ':a', "col:b", '$1', '?', 'it''s :c', x::int, $$ :d ? $$, y -- :e ?
/* :f ? */ from t where z = ?]], text)
  self:assert_equal({ "g" }, order)
end

function T:test_mixing_positional_and_named_is_an_error()
  local err = self:assert_error(function() sql.translate_placeholders("a = ? and b = :x", "dollar") end)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
end

function T:test_an_unknown_style_is_an_error()
  self:assert_true(core.is_instance_of(
    self:assert_error(function() sql.translate_placeholders("a", "colon") end), core.ArgumentError))
end

function T:test_bind_builds_the_parameter_list_in_order()
  local _, order = sql.translate_placeholders("a = :x and b = :y and c = :x", "question")
  self:assert_equal({ 1, 2, 1 }, sql.bind(order, { x = 1, y = 2 }))
  local _, positional = sql.translate_placeholders("select ?, ?", "question")
  self:assert_equal({ "a", "b" }, sql.bind(positional, { "a", "b" }))
end

function T:test_bind_rejects_a_missing_parameter_and_keeps_null()
  local _, order = sql.translate_placeholders("a = :x", "dollar")
  self:assert_error(function() sql.bind(order, {}) end)
  self:assert_equal(sql.NULL, sql.bind(order, { x = sql.NULL })[1])
end

function T:test_a_question_mark_of_a_text_with_native_dollar_numbers_is_left_alone()
  -- what the PostgreSQL translator writes for a raw `??` operator, which a driver scans again
  local text, order = sql.translate_placeholders('"data" ? \'k\' AND "id" = $1', "dollar")
  self:assert_equal('"data" ? \'k\' AND "id" = $1', text)
  self:assert_equal({}, order)
end

function T:test_numbered_question_placeholders_are_kept_and_counted_once()
  -- what the SQLite translator writes: `?1` may come after `?2`, and twice
  local text, order = sql.translate_placeholders("b = ?2 AND a = ?1 AND c = ?1", "question")
  self:assert_equal("b = ?2 AND a = ?1 AND c = ?1", text)
  self:assert_equal({ 1, 2 }, order)
  local err = self:assert_error(function() sql.translate_placeholders("a = ?1 AND b = ?", "question") end)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
end

function T:test_a_backslash_escape_literal_does_not_hide_what_follows_it()
  local _, escaped = sql.translate_placeholders([[a LIKE ?1 ESCAPE '\' AND b = ?2]], "question")
  self:assert_equal({ 1, 2 }, escaped)
  local text, order = sql.translate_placeholders([[a LIKE ? ESCAPE '\' AND b = ?]], "dollar")
  self:assert_equal([[a LIKE $1 ESCAPE '\' AND b = $2]], text)
  self:assert_equal({ 1, 2 }, order)
  -- standard-conforming strings: only an `E'...'` literal escapes with the backslash
  self:assert_equal([[x = 'C:\' AND y = $1]], (sql.translate_placeholders([[x = 'C:\' AND y = ?]], "dollar")))
  self:assert_equal([[x = E'\'?' AND y = $1]], (sql.translate_placeholders([[x = E'\'?' AND y = ?]], "dollar")))
  -- MySQL escapes in any literal
  self:assert_equal([[x = '\'?' AND y = ?]], (sql.translate_placeholders([[x = '\'?' AND y = ?]], "question")))
end

return core.finalise(T)
