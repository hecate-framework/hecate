---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field, inject-field, assign-type-mismatch
local test = require("hecate.test")
local core = require("hecate.core")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local orm = require("hecate.orm")
local T = test.Case("OrmRepositoryTest")

local User = core.class("User", nil, { implements = { orm.Entity } })
function User.entity()
  return orm.entity({ relation = "users", key = { "id" }, generated = { "id" },
    attributes = { id = schema.integer(), email = schema.string() } })
end
core.finalise(User)

local function setup()
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  driver:respond("^SELECT", sql.ResultSet({ columns = { { name = "id" }, { name = "email" } },
    rows = { { 1, "a@b.c" }, { 2, "d@e.f" } } }))
  return driver, orm.UnitOfWork(sql.Pool({ driver = driver, url = "fake://" }))
end

local function last(driver)
  local list = driver.connections[1].statements
  return list[#list]
end

function T:test_where_translates_the_predicate_and_tracks_the_entities()
  local driver, uow = setup()
  local users = uow:repository(User)
  local found = users:where(users.metadata:attribute("email"):equals("a@b.c"), { limit = 5 })
  self:assert_equal(2, #found)
  self:assert_equal("managed", uow:state(found[1]))
  local record = last(driver)
  self:assert_true(record.text:find("WHERE", 1, true) ~= nil, record.text)
  self:assert_true(record.text:find("LIMIT", 1, true) ~= nil, record.text)
  self:assert_equal("a@b.c", record.parameters[1])
  uow:close()
end

function T:test_find_answers_from_the_identity_map_without_a_query()
  local driver, uow = setup()
  local users = uow:repository(User)
  users:all()
  local count = #driver.connections[1].statements
  local user = users:find(2)
  self:assert_equal("d@e.f", user.email)
  self:assert_equal(count, #driver.connections[1].statements)
  uow:close()
end

function T:test_find_queries_by_key_when_unknown_and_checks_the_key_arity()
  local driver, uow = setup()
  local users = uow:repository(User)
  self:assert_not_nil(users:find(1))
  self:assert_equal(1, last(driver).parameters[1])
  self:assert_error(function() users:find(1, 2) end)
  uow:close()
end

function T:test_find_by_orders_the_attributes_and_refuses_unknown_ones()
  local driver, uow = setup()
  local users = uow:repository(User)
  users:find_by({ id = 1, email = "a" })
  self:assert_equal("a", last(driver).parameters[1]) -- by attribute name: email, then id
  self:assert_equal(1, last(driver).parameters[2])
  self:assert_error(function() users:find_by({ nope = 1 }) end)
  self:assert_error(function() users:find_by({}) end)
  uow:close()
end

function T:test_a_repository_is_cached_per_class_and_can_be_derived()
  local _, uow = setup()
  self:assert_true(uow:repository(User) == uow:repository(User))
  local Custom = core.class("UserRepository", orm.Repository)
  function Custom:by_email(email) return self:find_one_by({ email = email }) end
  core.finalise(Custom)
  local custom = Custom(uow, User)
  self:assert_equal("a@b.c", custom:by_email("a@b.c").email)
  uow:close()
end

function T:test_a_page_takes_a_limit_and_an_offset_together()
  local driver, uow = setup()
  uow:repository(User):all({ limit = 2, offset = 4 })
  local text = last(driver).text
  self:assert_true(text:find("LIMIT", 1, true) ~= nil and text:find("OFFSET", 1, true) ~= nil, text)
  uow:close()
end

return T
