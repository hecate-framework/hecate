---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field, inject-field
local test = require("hecate.test")
local core = require("hecate.core")
local schema = require("hecate.schema")
local orm = require("hecate.orm")
local T = test.Case("OrmMetadataTest")

local function user_class(declaration)
  local User = core.class("User", nil, { implements = { orm.Entity } })
  function User.entity() return orm.entity(declaration) end
  core.finalise(User)
  return User
end

local function valid()
  return { relation = "users", key = { "id" }, generated = { "id" },
    attributes = { id = schema.integer(), email = schema.string(), active = schema.boolean() } }
end

function T:test_of_reads_the_declaration_once_and_caches_it()
  local User = user_class(valid())
  local meta = orm.of(User)
  self:assert_equal("users", meta.relation_name)
  self:assert_equal({ "active", "email", "id" }, meta.attribute_names)
  self:assert_equal({ "id" }, meta.key_names)
  self:assert_true(meta:is_generated("id"))
  self:assert_false(meta:is_generated("email"))
  self:assert_true(orm.of(User) == meta)
end

function T:test_attribute_gives_a_reference_for_the_query_builders()
  local meta = orm.of(user_class(valid()))
  self:assert_not_nil(meta:attribute("email"):equals("a@b.c"))
  self:assert_error(function() meta:attribute("nope") end)
end

function T:test_key_of_reads_the_key_values_in_order()
  local d = valid()
  d.key = { "id", "email" }
  local meta = orm.of(user_class(d))
  self:assert_equal({ 7, "a" }, meta:key_of({ id = 7, email = "a" }))
end

function T:test_a_class_without_the_interface_is_refused()
  local Plain = core.class("Plain")
  core.finalise(Plain)
  self:assert_error(function() orm.of(Plain) end)
  self:assert_error(function() orm.of({}) end)
end

function T:test_bad_declarations_are_refused()
  local function bad(change)
    local d = valid()
    change(d)
    self:assert_error(function() orm.entity(d) end)
  end
  bad(function(d) d.relation = "" end)
  bad(function(d) d.attributes = {} end)
  bad(function(d) d.attributes.email = "string" end)
  bad(function(d) d.key = {} end)
  bad(function(d) d.key = { "missing" } end)
  bad(function(d) d.key = { "id", "id" } end)
  bad(function(d) d.generated = { "missing" } end)
end

function T:test_the_representation_keeps_the_mapped_attributes_and_no_association()
  local Customer = core.class("RepCustomer", nil, { implements = { orm.Entity, schema.Representable } })
  function Customer.entity()
    return orm.entity({ relation = "customers", key = { "id" }, attributes = { id = schema.integer(), name = schema.string() },
      associations = { friends = { kind = "has_many", target = function() return Customer end, foreign_key = { "id" } } } })
  end
  function Customer.schema() return orm.of(Customer):representation() end
  core.finalise(Customer)
  local customer = Customer()
  customer.id, customer.name, customer.friends, customer.secret = 1, "Ada", { "x" }, "hidden"
  local plain = orm.of(Customer):representation():represent(customer)
  self:assert_equal(plain.id, 1)
  self:assert_equal(plain.name, "Ada")
  self:assert_equal(plain.friends, nil)
  self:assert_equal(plain.secret, nil)
end

function T:test_an_unknown_attribute_name_is_quoted_and_bounded()
  local meta = orm.of(user_class(valid()))
  local ok, err = pcall(function() meta:attribute("x\nFAKE" .. ("y"):rep(200)) end)
  self:assert_false(ok)
  self:assert_nil(err.message:find("\n", 1, true))
  self:assert_true(#err.message < 200)
  self:assert_nil(err.context.attribute:find("\n", 1, true))
  self:assert_true(#err.context.attribute < 80)
end

return T
