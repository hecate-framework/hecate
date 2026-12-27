---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field, inject-field, assign-type-mismatch
local test = require("hecate.test")
local core = require("hecate.core")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local orm = require("hecate.orm")
local T = test.Case("OrmUnitOfWorkTest")

local User = core.class("User", nil, { implements = { orm.Entity } })
function User.entity()
  return orm.entity({ relation = "users", key = { "id" }, generated = { "id" },
    attributes = { id = schema.integer(), email = schema.string(), nickname = schema.optional(schema.string()) } })
end
core.finalise(User)

local function setup(dialect)
  local driver = sql.FakeDriver({ dialect = dialect or "postgresql" })
  local pool = sql.Pool({ driver = driver, url = "fake://", max_size = 2 })
  return driver, pool
end

local function texts(driver)
  local list = {}
  for _, connection in ipairs(driver.connections) do
    for _, record in ipairs(connection.statements) do list[#list + 1] = record.text end
  end
  return list
end

function T:test_an_empty_change_set_opens_no_connection_and_no_transaction()
  local driver, pool = setup()
  local uow <close> = orm.UnitOfWork(pool)
  uow:commit()
  self:assert_equal(0, #driver.connections)
end

function T:test_commit_inserts_in_one_transaction_and_takes_the_generated_key()
  local driver, pool = setup()
  driver:respond("^INSERT", sql.ResultSet({ columns = {}, rows = {}, last_insert_id = 41 }))
  local uow <close> = orm.UnitOfWork(pool)
  local user = uow:add(core.allocate(User))
  user.email = "a@b.c"
  uow:commit()
  local list = texts(driver)
  self:assert_equal("BEGIN", list[1])
  self:assert_true(list[2]:find("INSERT INTO", 1, true) ~= nil, list[2])
  self:assert_equal("COMMIT", list[3])
  self:assert_equal(41, user.id)
  self:assert_equal("managed", uow:state(user))
  self:assert_true(uow:get(User, 41) == user)
end

function T:test_a_second_commit_with_no_change_sends_nothing()
  local driver, pool = setup()
  driver:respond("^INSERT", sql.ResultSet({ columns = {}, rows = {}, last_insert_id = 1 }))
  local uow <close> = orm.UnitOfWork(pool)
  uow:add(core.allocate(User)).email = "a"
  uow:commit()
  local count = #texts(driver)
  uow:commit()
  self:assert_equal(count, #texts(driver))
end

local function loaded(uow)
  return uow:attach(User, { id = 3, email = "old", nickname = sql.NULL })
end

function T:test_attach_returns_the_same_instance_for_the_same_identity()
  local _, pool = setup()
  local uow <close> = orm.UnitOfWork(pool)
  local first, again = loaded(uow), loaded(uow)
  self:assert_true(first == again)
  self:assert_equal("old", first.email)
  self:assert_equal(nil, first.nickname)
end

function T:test_commit_updates_only_the_changed_attributes()
  local driver, pool = setup()
  local uow <close> = orm.UnitOfWork(pool)
  local user = loaded(uow)
  user.email = "new"
  uow:commit()
  local list = texts(driver)
  self:assert_equal("BEGIN", list[1])
  self:assert_true(list[2]:find("UPDATE", 1, true) ~= nil and list[2]:find("email", 1, true) ~= nil, list[2])
  self:assert_true(list[2]:find("nickname", 1, true) == nil, list[2])
  uow:commit()
  self:assert_equal(3, #texts(driver))
end

function T:test_changing_a_key_is_refused_and_rolls_back()
  local driver, pool = setup()
  local uow <close> = orm.UnitOfWork(pool)
  local user = loaded(uow)
  user.id = 9
  self:assert_error(function() uow:commit() end)
  local list = texts(driver)
  self:assert_equal("ROLLBACK", list[#list])
end

function T:test_remove_deletes_and_forgets_the_entity()
  local driver, pool = setup()
  local uow <close> = orm.UnitOfWork(pool)
  local user = loaded(uow)
  uow:remove(user)
  self:assert_equal("removed", uow:state(user))
  uow:commit()
  self:assert_true(texts(driver)[2]:find("DELETE FROM", 1, true) ~= nil)
  self:assert_equal(nil, uow:state(user))
  self:assert_equal(nil, uow:get(User, 3))
end

function T:test_removing_a_new_entity_sends_nothing()
  local driver, pool = setup()
  local uow <close> = orm.UnitOfWork(pool)
  local user = uow:add(core.allocate(User))
  uow:remove(user)
  uow:commit()
  self:assert_equal(0, #driver.connections)
end

function T:test_a_failed_commit_rolls_back_and_keeps_the_state()
  local driver, pool = setup()
  driver:respond("^INSERT", sql.IntegrityViolationError("duplicate"))
  local uow <close> = orm.UnitOfWork(pool)
  local user = uow:add(core.allocate(User))
  user.email = "a"
  self:assert_error(function() uow:commit() end)
  self:assert_equal("new", uow:state(user))
  local list = texts(driver)
  self:assert_equal("ROLLBACK", list[#list])
end

function T:test_a_failed_commit_clears_the_generated_keys_it_assigned()
  local driver, pool = setup()
  driver:respond("^INSERT", sql.ResultSet({ columns = {}, rows = {}, last_insert_id = 41 }))
  driver:respond("^UPDATE", sql.IntegrityViolationError("duplicate"))
  local uow <close> = orm.UnitOfWork(pool)
  local user = uow:add(core.allocate(User))
  user.email = "a"
  local other = loaded(uow)
  other.email = "changed"
  self:assert_error(function() uow:commit() end)
  self:assert_equal(nil, user.id)
end

function T:test_close_gives_the_connection_back_and_refuses_later_use()
  local driver, pool = setup()
  local uow = orm.UnitOfWork(pool)
  loaded(uow).email = "x"
  uow:commit()
  uow:close()
  uow:close()
  self:assert_equal(1, driver.connections[1].resets)
  self:assert_error(function() uow:commit() end)
end

function T:test_composite_keys_with_embedded_separators_do_not_share_an_identity()
  local Pair = core.class("Pair", nil, { implements = { orm.Entity } })
  function Pair.entity()
    return orm.entity({ relation = "pairs", key = { "a", "b" },
      attributes = { a = schema.string(), b = schema.string() } })
  end
  core.finalise(Pair)
  local _, pool = setup()
  local uow <close> = orm.UnitOfWork(pool)
  local first = uow:attach(Pair, { a = "x\0string:y", b = "z" })
  local second = uow:attach(Pair, { a = "x", b = "y\0string:z" })
  self:assert_true(first ~= second)
  self:assert_true(uow:get(Pair, "x", "y\0string:z") == second)
end

return T
