---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field, inject-field, assign-type-mismatch
local test = require("hecate.test")
local core = require("hecate.core")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local log = require("hecate.log")
local orm = require("hecate.orm")
local T = test.Case("OrmAssociationTest")

local Order, Tag
local Customer = core.class("Customer", nil, { implements = { orm.Entity } })
function Customer.entity()
  return orm.entity({ relation = "customers", key = { "id" }, generated = { "id" },
    attributes = { id = schema.integer(), name = schema.string() },
    associations = { orders = { kind = "has_many", target = function() return Order end, foreign_key = { "customer_id" } } } })
end
core.finalise(Customer)

Order = core.class("Order", nil, { implements = { orm.Entity } })
function Order.entity()
  return orm.entity({ relation = "orders", key = { "id" }, generated = { "id" },
    attributes = { id = schema.integer(), customer_id = schema.integer() },
    associations = {
      customer = { kind = "belongs_to", target = Customer, foreign_key = { "customer_id" } },
      tags = { kind = "many_to_many", target = function() return Tag end,
        through = { relation = "order_tags", source_key = { "order_id" }, target_key = { "tag_id" } } },
      receipt = { kind = "has_one", target = Customer, foreign_key = { "id" } },
    } })
end
core.finalise(Order)

Tag = core.class("Tag", nil, { implements = { orm.Entity } })
function Tag.entity()
  return orm.entity({ relation = "tags", key = { "id" }, attributes = { id = schema.integer(), label = schema.string() } })
end
core.finalise(Tag)

local function setup()
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  driver:respond("FROM \"customers\"", sql.ResultSet({ columns = { { name = "id" }, { name = "name" } },
    rows = { { 1, "Ada" }, { 2, "Bob" } } }))
  driver:respond("FROM \"orders\"", sql.ResultSet({ columns = { { name = "id" }, { name = "customer_id" } },
    rows = { { 10, 1 }, { 11, 1 }, { 12, 2 } } }))
  driver:respond("FROM \"order_tags\"", sql.ResultSet({ columns = { { name = "order_id" }, { name = "tag_id" } },
    rows = { { 10, 7 }, { 11, 7 }, { 11, 8 } } }))
  driver:respond("FROM \"tags\"", sql.ResultSet({ columns = { { name = "id" }, { name = "label" } },
    rows = { { 7, "red" }, { 8, "blue" } } }))
  return driver, orm.UnitOfWork(sql.Pool({ driver = driver, url = "fake://" }))
end

local function statements(driver) return driver.connections[1].statements end

function T:test_with_loads_a_has_many_in_one_query_and_groups_by_owner()
  local driver, uow = setup()
  local customers = uow:repository(Customer):all({ with = { "orders" } })
  self:assert_equal(2, #customers[1].orders)
  self:assert_equal(1, #customers[2].orders)
  self:assert_equal(2, #statements(driver))
  self:assert_true(uow:is_loaded(customers[1], "orders"))
  uow:close()
end

function T:test_belongs_to_and_the_identity_map()
  local driver, uow = setup()
  local orders = uow:repository(Order):all({ with = { "customer" } })
  self:assert_equal("Ada", orders[1].customer.name)
  self:assert_true(orders[1].customer == orders[2].customer)
  self:assert_equal(2, #statements(driver))
  uow:close()
end

function T:test_many_to_many_goes_through_the_link_relation()
  local driver, uow = setup()
  local orders = uow:repository(Order):all({ with = { "tags" } })
  self:assert_equal(1, #orders[1].tags)
  self:assert_equal(2, #orders[2].tags)
  self:assert_equal(0, #orders[3].tags)
  self:assert_equal(3, #statements(driver))
  uow:close()
end

function T:test_nested_path_loads_one_query_per_level()
  local driver, uow = setup()
  local customers = uow:repository(Customer):all({ with = { "orders.tags" } })
  self:assert_equal(2, #customers[1].orders)
  self:assert_equal(4, #statements(driver))
  uow:close()
end

function T:test_load_one_entity_and_an_empty_association_is_marked_loaded()
  local _, uow = setup()
  local customers = uow:repository(Customer):all()
  uow:load(customers[2], "orders")
  self:assert_true(uow:is_loaded(customers[2], "orders"))
  self:assert_false(uow:is_loaded(customers[1], "orders"))
  uow:close()
end

function T:test_unknown_association_and_untracked_entity_are_refused()
  local _, uow = setup()
  local customers = uow:repository(Customer):all()
  self:assert_error(function() uow:load(customers, "nope") end)
  self:assert_error(function() uow:load(Customer(), "orders") end)
  uow:close()
end

function T:test_declarations_are_validated()
  local function declare(associations)
    return orm.entity({ relation = "r", key = { "id" }, attributes = { id = schema.integer() },
      associations = associations })
  end
  self:assert_error(function() declare({ id = { kind = "has_many", target = Tag, foreign_key = { "x" } } }) end)
  self:assert_error(function() declare({ a = { kind = "other", target = Tag } }) end)
  self:assert_error(function() declare({ a = { kind = "belongs_to", target = Tag, foreign_key = { "missing" } } }) end)
  self:assert_error(function() declare({ a = { kind = "many_to_many", target = Tag } }) end)
  self:assert_error(function() declare({ a = { kind = "has_many", target = 1, foreign_key = { "id" } } }) end)
end

function T:test_a_foreign_key_that_does_not_match_the_target_is_refused_at_first_use()
  local Bad = core.class("BadOwner", nil, { implements = { orm.Entity } })
  function Bad.entity()
    return orm.entity({ relation = "b", key = { "id" }, attributes = { id = schema.integer() },
      associations = { orders = { kind = "has_many", target = Order, foreign_key = { "nope" } } } })
  end
  core.finalise(Bad)
  self:assert_error(function() orm.of(Bad):association("orders") end)
end

local function n_plus_one_setup(options)
  local sink = log.MemorySink()
  options = options or {}
  options.logger = log.Logger({ sinks = { sink }, severity = "debug" })
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  driver:respond("FROM \"customers\"", sql.ResultSet({ columns = { { name = "id" }, { name = "name" } },
    rows = { { 1, "Ada" }, { 2, "Bob" }, { 3, "Cy" }, { 4, "Di" } } }))
  driver:respond("FROM \"orders\"", sql.ResultSet({ columns = { { name = "id" }, { name = "customer_id" } }, rows = {} }))
  local uow = orm.UnitOfWork(sql.Pool({ driver = driver, url = "fake://" }), { n_plus_one = options })
  return uow, sink, uow:repository(Customer):all()
end

function T:test_loading_one_entity_at_a_time_warns_once_at_the_threshold()
  local uow, sink, customers = n_plus_one_setup({ threshold = 3 })
  for _, customer in ipairs(customers) do uow:load(customer, "orders") end
  local warnings = {}
  for _, record in ipairs(sink:records()) do
    if record.message == "orm.n_plus_one" then warnings[#warnings + 1] = record end
  end
  self:assert_equal(#warnings, 1)
  self:assert_equal(warnings[1].fields.association, "orders")
  self:assert_equal(warnings[1].fields.count, 3)
  self:assert_equal(warnings[1].severity.name, "warning")
end

function T:test_loading_a_list_in_one_call_never_warns()
  local uow, sink, customers = n_plus_one_setup({ threshold = 2 })
  uow:load(customers, "orders")
  uow:load(customers, "orders")
  for _, record in ipairs(sink:records()) do self:assert_not_equal(record.message, "orm.n_plus_one") end
end

function T:test_the_detector_can_be_disabled()
  local sink = log.MemorySink()
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  driver:respond("FROM \"customers\"", sql.ResultSet({ columns = { { name = "id" }, { name = "name" } },
    rows = { { 1, "Ada" }, { 2, "Bob" } } }))
  driver:respond("FROM \"orders\"", sql.ResultSet({ columns = { { name = "id" }, { name = "customer_id" } }, rows = {} }))
  local uow = orm.UnitOfWork(sql.Pool({ driver = driver, url = "fake://" }),
    { n_plus_one = { threshold = 1, logger = log.Logger({ sinks = { sink } }) } })
  local off = orm.UnitOfWork(sql.Pool({ driver = driver, url = "fake://" }),
    { n_plus_one = false })
  for _, customer in ipairs(off:repository(Customer):all()) do off:load(customer, "orders") end
  self:assert_equal(#sink:records(), 0)
  self:assert_equal(uow ~= nil, true)
end

function T:test_a_bad_threshold_is_refused()
  local pool = sql.Pool({ driver = sql.FakeDriver({ dialect = "postgresql" }), url = "fake://" })
  self:assert_error(function() orm.UnitOfWork(pool, { n_plus_one = { threshold = 0 } }) end)
  self:assert_error(function() orm.UnitOfWork(pool, { n_plus_one = 3 }) end)
end

function T:test_a_path_deeper_than_the_limit_or_not_a_string_is_refused_as_an_argument_error()
  local _, uow = setup()
  local customers = uow:repository(Customer):all()
  local ok, err = pcall(function() uow:load(customers, "a.b.c.d.e.f") end)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
  ok, err = pcall(function() uow:load(customers, { 42 }) end)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
  ok, err = pcall(function() uow:load(customers, 42) end)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
  uow:close()
end

function T:test_an_unknown_association_name_is_quoted_and_bounded_in_the_message_and_context()
  local _, uow = setup()
  local customers = uow:repository(Customer):all()
  local name = "x\nFAKE LOG LINE" .. ("y"):rep(200)
  local ok, err = pcall(function() uow:load(customers, name) end)
  self:assert_false(ok)
  self:assert_nil(err.message:find("\n", 1, true))
  self:assert_true(#err.message < 200)
  self:assert_true(type(err.context.association) == "string" and #err.context.association < 80)
  self:assert_nil(err.context.association:find("\n", 1, true))
  uow:close()
end

return T
