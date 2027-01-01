local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local T = test.Case("SqlFixtureTest")

local function texts(connection)
  local out = {}
  for _, s in ipairs(connection.statements) do out[#out + 1] = s.text end
  return table.concat(out, "|")
end

local function run(case, name, driver)
  core.finalise(case)
  local instance = case()
  instance.driver = driver
  case.set_up(instance)
  local ok, failure = pcall(case[name], instance)
  case.tear_down(instance)
  return ok, failure, instance
end

local function make_case(driver)
  local Case = test.Case("Inner")
  sql.fixture.transactional(Case, { connect = function(self) return self.driver:connect("fake") end })
  return Case
end

function T:test_a_test_runs_between_begin_and_rollback()
  local driver = sql.FakeDriver()
  local Case = make_case(driver)
  function Case:test_x() self.connection:execute("INSERT 1") end
  local ok = run(Case, "test_x", driver)
  self:assert_true(ok)
  self:assert_equal(texts(driver.connections[1]), "BEGIN|INSERT 1|ROLLBACK")
  self:assert_true(driver.connections[1].closed)
end

function T:test_the_rollback_happens_when_the_test_fails()
  local driver = sql.FakeDriver()
  local Case = make_case(driver)
  function Case:test_x() error("boom", 0) end
  local ok, failure = run(Case, "test_x", driver)
  self:assert_true(not ok)
  self:assert_equal(texts(driver.connections[1]), "BEGIN|ROLLBACK")
end

function T:test_code_under_test_gets_savepoints()
  local driver = sql.FakeDriver()
  local Case = make_case(driver)
  function Case:test_x() sql.transaction(self.connection, function() end) end
  run(Case, "test_x", driver)
  self:assert_equal(texts(driver.connections[1]), "BEGIN|SAVEPOINT hecate_sp_2|RELEASE SAVEPOINT hecate_sp_2|ROLLBACK")
end

function T:test_the_existing_lifecycle_runs_inside_the_transaction()
  local driver = sql.FakeDriver()
  local Case = test.Case("Inner")
  function Case:set_up() self.connection:execute("SEED") end
  function Case:tear_down() self.connection:execute("CLEAN") end
  sql.fixture.transactional(Case, { connect = function(self) return self.driver:connect("fake") end })
  function Case:test_x() end
  run(Case, "test_x", driver)
  self:assert_equal(texts(driver.connections[1]), "BEGIN|SEED|CLEAN|ROLLBACK")
end

function T:test_connect_is_required()
  ---@type any
  local incomplete = { field = "x" }
  local ok, err = pcall(sql.fixture.transactional, test.Case("X"), incomplete)
  self:assert_true(not ok and core.is_instance_of(err, core.ArgumentError))
end

function T:test_worker_schema_names()
  self:assert_equal(sql.fixture.worker_schema("app_test", 4242), "app_test_4242")
  local ok, err = pcall(sql.fixture.worker_schema, "bad name", 1)
  self:assert_true(not ok and core.is_instance_of(err, core.ArgumentError))
  ok, err = pcall(sql.fixture.worker_schema, "app", "1; DROP")
  self:assert_true(not ok)
end

function T:test_create_worker_schema()
  local driver = sql.FakeDriver()
  local connection = driver:connect("fake")
  local name, drop = sql.fixture.create_worker_schema(connection, "app", 7)
  drop()
  self:assert_equal(name, "app_7")
  self:assert_equal(texts(connection), "CREATE SCHEMA app_7|SET search_path TO app_7|DROP SCHEMA app_7 CASCADE")
end

function T:test_a_failing_set_up_rolls_back_and_releases()
  -- the runner calls no tear_down after a set_up that failed
  local driver = sql.FakeDriver()
  local Case = test.Case("Inner")
  function Case:set_up() error("seed failed", 0) end
  sql.fixture.transactional(Case, { connect = function(self) return self.driver:connect("fake") end })
  core.finalise(Case)
  local instance = Case()
  instance.driver = driver
  local ok, failure = pcall(Case.set_up, instance)
  self:assert_true(not ok)
  self:assert_equal(failure, "seed failed")
  self:assert_equal(texts(driver.connections[1]), "BEGIN|ROLLBACK")
  self:assert_true(driver.connections[1].closed)
end

return T
