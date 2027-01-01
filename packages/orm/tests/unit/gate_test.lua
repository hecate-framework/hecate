---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field, inject-field, assign-type-mismatch
-- Behaviour found missing or wrong by the Phase 4 gate.
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local log = require("hecate.log")
local orm = require("hecate.orm")
local T = test.Case("OrmGateTest")

local Book
local Author = core.class("GateAuthor", nil, { implements = { orm.Entity, schema.Representable } })
function Author.entity()
  return orm.entity({ relation = "authors", key = { "id" },
    attributes = { id = schema.integer(), name = schema.string() },
    associations = { books = { kind = "has_many", target = function() return Book end, foreign_key = { "author_id" } } } })
end
function Author.schema()
  return schema.object({ id = schema.integer(), name = schema.string(),
    books = schema.optional(schema.array(schema.object({ id = schema.integer() }))) })
end
core.finalise(Author)

Book = core.class("GateBook", nil, { implements = { orm.Entity } })
function Book.entity()
  return orm.entity({ relation = "books", key = { "id" },
    attributes = { id = schema.integer(), author_id = schema.integer() },
    associations = { author = { kind = "belongs_to", target = Author, foreign_key = { "author_id" } } } })
end
core.finalise(Book)

local Node = core.class("GateNode", nil, { implements = { orm.Entity } })
function Node.entity()
  return orm.entity({ relation = "nodes", key = { "id" },
    attributes = { id = schema.integer(), parent_id = schema.optional(schema.integer()) },
    associations = { parent = { kind = "belongs_to", target = function() return Node end, foreign_key = { "parent_id" } } } })
end
core.finalise(Node)

local Link = core.class("GateLink", nil, { implements = { orm.Entity } })
function Link.entity()
  return orm.entity({ relation = "links", key = { "a", "b" },
    attributes = { a = schema.integer(), b = schema.integer(), labels = schema.optional(schema.array(schema.string())) },
    associations = { peers = { kind = "many_to_many", target = Author,
      through = { relation = "link_authors", source_key = { "a", "b" }, target_key = { "author_id" } } } } })
end
core.finalise(Link)

local Stamped = core.class("GateStamped", nil, { implements = { orm.Entity } })
function Stamped.entity()
  return orm.entity({ relation = "stamped", key = { "id" }, generated = { "id", "created" },
    attributes = { id = schema.integer(), created = schema.string(), name = schema.string() } })
end
core.finalise(Stamped)

local function setup(dialect, options)
  local driver = sql.FakeDriver({ dialect = dialect or "postgresql" })
  local pool = sql.Pool({ driver = driver, url = "fake://", max_size = 2 })
  return driver, orm.UnitOfWork(pool, options), pool
end

local function texts(driver)
  local list = {}
  for _, connection in ipairs(driver.connections) do
    for _, record in ipairs(connection.statements) do list[#list + 1] = record.text:match("^%u+[^(]-\"[%w_]+\"") or record.text end
  end
  return list
end

local function new(uow, class, values)
  local entity = uow:add(core.allocate(class))
  for name, value in pairs(values) do entity[name] = value end
  return entity
end

function T:test_relation_gives_closed_attribute_references()
  local books = orm.relation(Book)
  self:assert_not_nil(books.author_id:equals(1))
  self:assert_error(function() return books.autor_id end)
  self:assert_true(orm.relation(Book) == books)
  self:assert_error(function() orm.relation({}) end)
end

function T:test_commit_orders_inserts_and_deletes_by_dependency()
  local driver, uow = setup()
  local book = new(uow, Book, { id = 1, author_id = 5 })
  local author = new(uow, Author, { id = 5, name = "A" })
  self:assert_true(uow:changes().inserts[1] == author)
  uow:commit()
  self:assert_equal({ "BEGIN", 'INSERT INTO "authors"', 'INSERT INTO "books"', "COMMIT" }, texts(driver))
  uow:remove(author)
  uow:remove(book)
  -- registered: book, author; reverse registration alone would delete the author first
  self:assert_true(uow:changes().deletes[1] == book)
  uow:close()
end

function T:test_commit_orders_a_self_reference_by_its_foreign_key_values()
  local _, uow = setup()
  local child = new(uow, Node, { id = 2, parent_id = 1 })
  local other = new(uow, Node, { id = 3 })
  local parent = new(uow, Node, { id = 1 })
  local inserts = uow:changes().inserts
  self:assert_true(inserts[1] == parent and inserts[2] == child and inserts[3] == other)
  uow:close()
end

function T:test_a_cycle_of_foreign_keys_keeps_every_entity()
  local _, uow = setup()
  new(uow, Node, { id = 1, parent_id = 2 })
  new(uow, Node, { id = 2, parent_id = 1 })
  self:assert_equal(2, #uow:changes().inserts)
  uow:close()
end

function T:test_adding_a_removed_entity_cancels_the_removal()
  local driver, uow = setup()
  local author = uow:attach(Author, { id = 1, name = "A" })
  uow:remove(author)
  uow:add(author)
  self:assert_equal("managed", uow:state(author))
  local set = uow:changes()
  self:assert_equal(0, #set.inserts + #set.updates + #set.deletes)
  uow:commit()
  self:assert_equal(0, #driver.connections)
  uow:close()
end

function T:test_a_failed_commit_keeps_the_order_of_the_change_set()
  local driver, uow = setup()
  local books = {}
  for id = 1, 5 do books[id] = uow:attach(Book, { id = id, author_id = 1 }) end
  for id = 1, 5 do uow:remove(books[id]) end
  local extra = new(uow, Book, { id = 9, author_id = 1 })
  driver:respond("^INSERT", sql.IntegrityViolationError("duplicate"))
  local before = uow:changes()
  self:assert_error(function() uow:commit() end)
  local after = uow:changes()
  for index = 1, 5 do self:assert_true(before.deletes[index] == after.deletes[index]) end
  self:assert_true(after.inserts[1] == extra)
  uow:close()
end

function T:test_find_refuses_an_unset_key_value()
  local driver, uow = setup()
  local links = uow:repository(Link)
  self:assert_error(function() links:find(nil, 2) end)
  self:assert_error(function() links:find(1, nil) end)
  self:assert_error(function() uow:repository(Author):find(nil) end)
  self:assert_equal(0, #driver.connections)
  uow:close()
end

function T:test_load_refuses_an_empty_path_and_mixed_classes()
  local sink = log.MemorySink()
  local _, uow = setup(nil, { n_plus_one = { threshold = 1, logger = log.Logger({ sinks = { sink } }) } })
  local author = uow:attach(Author, { id = 1, name = "A" })
  local book = uow:attach(Book, { id = 1, author_id = 1 })
  for _, path in ipairs({ "", ".books", "no such association" }) do
    local ok, failure = pcall(uow.load, uow, author, path)
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(failure, core.ArgumentError), tostring(failure))
  end
  self:assert_equal(0, #sink:records()) -- a refused name is never logged
  local ok, failure = pcall(uow.load, uow, { author, book }, "books")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(failure, core.ArgumentError), tostring(failure))
  uow:close()
end

function T:test_a_null_in_a_link_relation_links_nothing()
  local driver, uow = setup()
  driver:respond('FROM "link_authors"', sql.ResultSet({
    columns = { { name = "a" }, { name = "b" }, { name = "author_id" } },
    rows = { { 1, 1, sql.NULL } },
  }))
  local link = uow:attach(Link, { a = 1, b = 1 })
  uow:load(link, "peers")
  self:assert_equal(0, #link.peers)
  uow:close()
end

function T:test_a_table_attribute_changed_in_place_is_a_change()
  local _, uow = setup()
  local link = uow:attach(Link, { a = 1, b = 1, labels = { "x" } })
  self:assert_equal(0, #uow:changes().updates)
  link.labels[2] = "y"
  self:assert_equal(1, #uow:changes().updates)
  link.labels[2] = nil
  self:assert_equal(0, #uow:changes().updates)
  uow:close()
end

function T:test_the_last_inserted_identifier_goes_to_the_generated_key_only()
  local driver, uow = setup("mysql")
  driver:respond("^INSERT", sql.ResultSet({ columns = {}, rows = {}, last_insert_id = 41 }))
  local first = new(uow, Stamped, { name = "a" })
  local second = new(uow, Stamped, { id = 7, name = "b" })
  uow:commit()
  self:assert_equal(41, first.id)
  self:assert_nil(first.created)
  self:assert_nil(second.created)
  uow:close()
end

function T:test_close_forgets_the_tracked_entities()
  local _, uow = setup()
  local author = uow:attach(Author, { id = 1, name = "A" })
  uow:close()
  self:assert_nil(uow:state(author))
  self:assert_nil(uow:get(Author, 1))
end

function T:test_two_computations_asking_for_the_connection_borrow_one()
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  local slow = { connect = function(_, target) reactor.sleep(0.001) return driver:connect(target) end }
  local pool = sql.Pool({ driver = slow, url = "fake://", max_size = 2 })
  local uow = orm.UnitOfWork(pool)
  local seen = {}
  reactor.scope(function(scope)
    scope:fork(function() seen[1] = uow:connection() end)
    scope:fork(function() seen[2] = uow:connection() end)
  end)
  self:assert_true(seen[1] == seen[2])
  uow:close()
  self:assert_equal(0, pool:stats().lent)
end

function T:test_a_loaded_association_is_represented_when_the_schema_names_it()
  local driver, uow = setup()
  driver:respond('FROM "books"', sql.ResultSet({
    columns = { { name = "id" }, { name = "author_id" } }, rows = { { 10, 1 } } }))
  local author = uow:attach(Author, { id = 1, name = "A" })
  local whole = schema.of(Author)
  self:assert_nil(whole:represent(author).books) -- not loaded: omitted, nothing is queried
  self:assert_equal(0, #driver.connections)
  uow:load(author, "books")
  self:assert_equal(10, whole:represent(author).books[1].id)
  uow:close()
end

-- Invariant: entities never reference the database.
function T:test_an_entity_holds_its_attributes_and_loaded_associations_only()
  local driver, uow = setup()
  driver:respond('FROM "books"', sql.ResultSet({
    columns = { { name = "id" }, { name = "author_id" } }, rows = { { 10, 1 } } }))
  local author = new(uow, Author, { id = 1, name = "A" })
  uow:commit()
  uow:load(author, "books")
  local function names(entity)
    local list = {}
    for name in pairs(entity) do list[#list + 1] = name end
    table.sort(list)
    return list
  end
  self:assert_equal({ "books", "id", "name" }, names(author))
  self:assert_equal({ "author_id", "id" }, names(author.books[1]))
  uow:close()
end

return T
