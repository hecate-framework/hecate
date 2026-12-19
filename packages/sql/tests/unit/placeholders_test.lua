---@diagnostic disable: param-type-mismatch
local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local T = test.Case("SqlPlaceholdersTest")

function T:test_positional_to_dollar_style_is_unchanged()
  local text, order = sql.translate_placeholders("select * from t where a = $1 and b = $2", "dollar")
  self:assert_equal("select * from t where a = $1 and b = $2", text)
  self:assert_equal(2, #order)
end

function T:test_positional_to_question_style_repeats_a_reused_parameter()
  local text, order = sql.translate_placeholders("select $2, $1, $2", "question")
  self:assert_equal("select ?, ?, ?", text)
  self:assert_equal({ 2, 1, 2 }, order)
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
  local sql_text = [[select ':a', "col:b", '$1', 'it''s :c', x::int, $$ :d $1 $$, y -- :e
/* :f */ from t where z = :g]]
  local text, order = sql.translate_placeholders(sql_text, "question")
  self:assert_equal([[select ':a', "col:b", '$1', 'it''s :c', x::int, $$ :d $1 $$, y -- :e
/* :f */ from t where z = ?]], text)
  self:assert_equal({ "g" }, order)
end

function T:test_mixing_positional_and_named_is_an_error()
  local err = self:assert_error(function() sql.translate_placeholders("a = $1 and b = :x", "dollar") end)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
end

function T:test_an_unknown_style_is_an_error()
  self:assert_true(core.is_instance_of(
    self:assert_error(function() sql.translate_placeholders("a", "colon") end), core.ArgumentError))
end

function T:test_bind_builds_the_parameter_list_in_order()
  local _, order = sql.translate_placeholders("a = :x and b = :y and c = :x", "question")
  self:assert_equal({ 1, 2, 1 }, sql.bind(order, { x = 1, y = 2 }))
  local _, positional = sql.translate_placeholders("select $2, $1", "question")
  self:assert_equal({ "b", "a" }, sql.bind(positional, { "a", "b" }))
end

function T:test_bind_rejects_a_missing_parameter_and_keeps_null()
  local _, order = sql.translate_placeholders("a = :x", "dollar")
  self:assert_error(function() sql.bind(order, {}) end)
  self:assert_equal(sql.NULL, sql.bind(order, { x = sql.NULL })[1])
end

return core.finalise(T)
