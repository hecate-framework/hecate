-- The integration tests of the ORM against a real database (ADR 0011, "Verification"), one set of tests for the four
-- databases. A file of tests/integration registers them on its case with the names of its environment variables:
-- without the URL the tests are skipped visibly, and they fail when the `HECATE_REQUIRE_*` variable is 1. The driver is
-- loaded only when there is a URL: the package does not depend on any (check-boundaries reads src/ only).
--
-- The tests drop and create the relations named `orm_it_*`. Every foreign key is checked at once by the four databases,
-- so a wrong order of the writes fails.
---@diagnostic disable: need-check-nil, undefined-field, param-type-mismatch, inject-field
local core = require("hecate.core")
local schema = require("hecate.schema")
local query = require("hecate.query")
local sql = require("hecate.sql")
local orm = require("hecate.orm")

local definition = query.definition
local types = definition.types
local column = definition.attribute_definition

local M = {}

-- Entities ----------------------------------------------------------------------------------------------------------

local function entity_class(name, declare)
  local class = core.class(name, nil, { implements = { orm.Entity } })
  function class.entity() return orm.entity(declare()) end
  return core.finalise(class)
end

local Author, Book, Tag, Section, Seat, Node, Price, Switch, Toggle

Author = entity_class("Author", function()
  return { relation = "orm_it_authors", key = { "id" }, generated = { "id" },
    attributes = { id = schema.integer(), name = schema.string() },
    associations = { books = { kind = "has_many", target = function() return Book end, foreign_key = { "author_id" } } } }
end)
Book = entity_class("Book", function()
  return { relation = "orm_it_books", key = { "id" },
    attributes = { id = schema.integer(), title = schema.string(), author_id = schema.integer() },
    associations = {
      author = { kind = "belongs_to", target = Author, foreign_key = { "author_id" } },
      tags = { kind = "many_to_many", target = function() return Tag end,
        through = { relation = "orm_it_book_tags", source_key = { "book_id" }, target_key = { "tag_id" } } },
    } }
end)
Tag = entity_class("Tag", function()
  return { relation = "orm_it_tags", key = { "id" }, attributes = { id = schema.integer(), label = schema.string() },
    associations = {
      books = { kind = "many_to_many", target = Book,
        through = { relation = "orm_it_book_tags", source_key = { "tag_id" }, target_key = { "book_id" } } },
    } }
end)
Section = entity_class("Section", function()
  return { relation = "orm_it_sections", key = { "venue", "code" },
    attributes = { venue = schema.string(), code = schema.integer(), title = schema.string() },
    associations = { seats = { kind = "has_many", target = function() return Seat end,
      foreign_key = { "venue", "section_code" } } } }
end)
Seat = entity_class("Seat", function()
  return { relation = "orm_it_seats", key = { "venue", "section_code", "number" },
    attributes = { venue = schema.string(), section_code = schema.integer(), number = schema.integer(),
      label = schema.string() },
    associations = { section = { kind = "belongs_to", target = Section, foreign_key = { "venue", "section_code" } } } }
end)
Node = entity_class("Node", function()
  return { relation = "orm_it_nodes", key = { "id" },
    attributes = { id = schema.integer(), parent_id = schema.optional(schema.integer()) },
    associations = { parent = { kind = "belongs_to", target = function() return Node end, foreign_key = { "parent_id" } } } }
end)
Price = entity_class("Price", function()
  return { relation = "orm_it_prices", key = { "amount" },
    attributes = { amount = schema.any(), label = schema.string() }, types = { amount = types.decimal(12, 2) } }
end)

-- a boolean key, and a link relation that holds it
Switch = entity_class("Switch", function()
  return { relation = "orm_it_switches", key = { "on" },
    attributes = { on = schema.boolean(), active = schema.optional(schema.boolean()) },
    types = { on = types.boolean, active = types.boolean },
    associations = { toggles = { kind = "many_to_many", target = Toggle,
      through = { relation = "orm_it_switch_toggles", source_key = { "switch_on" }, target_key = { "toggle_id" } } } } }
end)
Toggle = entity_class("Toggle", function()
  return { relation = "orm_it_toggles", key = { "id" }, attributes = { id = schema.integer() } }
end)

local function record_class(postgresql)
  return entity_class("Record", function()
    local declared = { id = types.uuid, day = types.date, at = types.timestamp, instant = types.timestamp_with_time_zone,
      amount = types.decimal(12, 2) }
    if postgresql then
      declared.words, declared.numbers = types.array(types.text), types.array(types.integer)
      declared.days, declared.amounts = types.array(types.date), types.array(types.decimal(12, 2))
    end
    local attributes = {}
    for name in pairs(declared) do attributes[name] = schema.any() end
    return { relation = "orm_it_records", key = { "id" }, attributes = attributes, types = declared }
  end)
end

-- The database ------------------------------------------------------------------------------------------------------

-- in the order they can be dropped
local RELATIONS = { "orm_it_book_tags", "orm_it_books", "orm_it_authors", "orm_it_tags", "orm_it_seats",
  "orm_it_sections", "orm_it_nodes", "orm_it_prices", "orm_it_records", "orm_it_switch_toggles", "orm_it_switches",
  "orm_it_toggles" }

local function not_null(name, data_type, options)
  options = options or {}
  options.not_null = true
  return column(name, data_type, options)
end

local function create(connection, postgresql)
  local function relation(name, ...) connection:execute(definition.create_relation(name, ...)) end
  for _, name in ipairs(RELATIONS) do
    connection:execute(definition.drop_relation(name, { if_exists = true }))
  end
  relation("orm_it_authors", not_null("id", types.integer, { identity = true }), not_null("name", types.varchar(40)),
    definition.primary_key({ "id" }), definition.unique({ "name" }))
  relation("orm_it_books", not_null("id", types.integer), not_null("title", types.varchar(40)),
    not_null("author_id", types.integer), definition.primary_key({ "id" }), definition.unique({ "title" }),
    definition.foreign_key({ "author_id" }, "orm_it_authors", { "id" }))
  relation("orm_it_tags", not_null("id", types.integer), not_null("label", types.varchar(40)),
    definition.primary_key({ "id" }))
  relation("orm_it_book_tags", not_null("book_id", types.integer), not_null("tag_id", types.integer),
    definition.primary_key({ "book_id", "tag_id" }),
    definition.foreign_key({ "book_id" }, "orm_it_books", { "id" }),
    definition.foreign_key({ "tag_id" }, "orm_it_tags", { "id" }))
  relation("orm_it_sections", not_null("venue", types.varchar(20)), not_null("code", types.integer),
    not_null("title", types.varchar(40)), definition.primary_key({ "venue", "code" }))
  relation("orm_it_seats", not_null("venue", types.varchar(20)), not_null("section_code", types.integer),
    not_null("number", types.integer), not_null("label", types.varchar(40)),
    definition.primary_key({ "venue", "section_code", "number" }),
    definition.foreign_key({ "venue", "section_code" }, "orm_it_sections", { "venue", "code" }))
  relation("orm_it_nodes", not_null("id", types.integer), column("parent_id", types.integer),
    definition.primary_key({ "id" }), definition.foreign_key({ "parent_id" }, "orm_it_nodes", { "id" }))
  relation("orm_it_prices", not_null("amount", types.decimal(12, 2)), not_null("label", types.varchar(40)),
    definition.primary_key({ "amount" }))
  local record = { not_null("id", types.uuid), column("day", types.date), column("at", types.timestamp),
    column("instant", types.timestamp_with_time_zone), column("amount", types.decimal(12, 2)),
    definition.primary_key({ "id" }) }
  if postgresql then
    table.insert(record, 2, column("words", types.array(types.text)))
    table.insert(record, 3, column("numbers", types.array(types.integer)))
    table.insert(record, 4, column("days", types.array(types.date)))
    table.insert(record, 5, column("amounts", types.array(types.decimal(12, 2))))
  end
  relation("orm_it_records", table.unpack(record))
  relation("orm_it_switches", not_null("on", types.boolean), column("active", types.boolean),
    definition.primary_key({ "on" }))
  relation("orm_it_toggles", not_null("id", types.integer), definition.primary_key({ "id" }))
  relation("orm_it_switch_toggles", not_null("switch_on", types.boolean), not_null("toggle_id", types.integer),
    definition.primary_key({ "switch_on", "toggle_id" }))
end

local function new(uow, class, values)
  local entity = core.allocate(class)
  for name, value in pairs(values) do entity[name] = value end
  return uow:add(entity)
end

local function count(pool, relation)
  return pool:with(function(connection)
    return connection:query("SELECT COUNT(*) FROM " .. relation):scalar()
  end)
end

local function list(entities, attribute)
  local values = {}
  for index, entity in ipairs(entities) do values[index] = entity[attribute] end
  table.sort(values)
  return values
end

-- Links of a many_to_many are not written by the unit of work (documented limit).
local function link(pool, book_id, tag_id)
  pool:with(function(connection)
    connection:execute(query.insert(query.relation("orm_it_book_tags"), { "book_id", "tag_id" })
      :values({ book_id, tag_id }))
  end)
end

-- One author (a generated key, so its own commit), two books, two tags, three links.
local function library(pool)
  local uow <close> = orm.UnitOfWork(pool)
  local herbert = new(uow, Author, { name = "Herbert" })
  uow:commit()
  new(uow, Book, { id = 1, title = "Dune", author_id = herbert.id })
  new(uow, Book, { id = 2, title = "Dune Messiah", author_id = herbert.id })
  new(uow, Tag, { id = 10, label = "classic" })
  new(uow, Tag, { id = 20, label = "desert" })
  uow:commit()
  link(pool, 1, 10)
  link(pool, 1, 20)
  link(pool, 2, 20)
  return herbert.id
end

-- The tests ---------------------------------------------------------------------------------------------------------

local tests = {}

function tests.generated_keys_are_read_back_and_the_entity_round_trips(self, pool)
  local id
  do
    local uow <close> = orm.UnitOfWork(pool)
    local author = new(uow, Author, { name = "Émile 'Zola' \\ \"x\"" })
    uow:commit()
    id = author.id
    self:assert_equal("integer", math.type(id))
    self:assert_equal("managed", uow:state(author))
    self:assert_true(uow:get(Author, id) == author)
    author.name = "Zola"
    self:assert_equal(1, #uow:changes().updates)
    uow:commit()
    self:assert_equal(0, #uow:changes().updates)
  end
  local uow <close> = orm.UnitOfWork(pool)
  local author = uow:repository(Author):find(id)
  self:assert_equal("Zola", author.name)
  uow:remove(author)
  uow:commit()
  self:assert_equal(0, count(pool, "orm_it_authors"))
end

function tests.typed_attributes_round_trip(self, pool, context)
  local Record, postgresql = context.Record, context.postgresql
  local id = sql.Uuid("12345678-1234-5678-1234-567812345678")
  local day = sql.Date(2024, 2, 29)
  local at = sql.Timestamp(day, 13, 14, 15.123456)
  local instant = sql.Timestamp(sql.Date(1999, 12, 31), 23, 59, 59.5)
  local amount = sql.Decimal("-1234567.05")
  do
    local uow <close> = orm.UnitOfWork(pool)
    local values = { id = id, day = day, at = at, instant = instant, amount = amount }
    if postgresql then
      values.words = { "a,b", 'q"uote', "back\\slash", "{}", "NULL", "", sql.NULL }
      values.numbers, values.days = {}, { day, sql.NULL }
      values.amounts = { amount, sql.Decimal("0.10") }
    end
    new(uow, Record, values)
    uow:commit()
  end
  do
    local uow <close> = orm.UnitOfWork(pool)
    local found = uow:repository(Record):find(id)
    self:assert_true(found.id == id)
    self:assert_true(found.day == day)
    self:assert_equal(tostring(at), tostring(found.at))
    self:assert_equal(tostring(instant), tostring(found.instant))
    self:assert_true(found.amount == amount, tostring(found.amount))
    if postgresql then
      self:assert_equal(7, #found.words)
      for index, word in ipairs({ "a,b", 'q"uote', "back\\slash", "{}", "NULL", "" }) do
        self:assert_equal(word, found.words[index])
      end
      self:assert_true(found.words[7] == sql.NULL)
      self:assert_equal(0, #found.numbers)
      self:assert_equal(tostring(day), tostring(found.days[1]))
      self:assert_true(found.days[2] == sql.NULL)
      self:assert_equal(tostring(amount), tostring(found.amounts[1]))
      self:assert_equal("0.10", tostring(found.amounts[2]))
    end
    -- reading changes nothing
    self:assert_equal(0, #uow:changes().updates)
    -- a value read can be written again
    found.day, found.amount = sql.Date(2025, 1, 1), sql.Decimal("0.01")
    if postgresql then
      found.numbers = { 3, 1, 2 }
      found.days[2] = sql.Date(2000, 1, 1)
      found.amounts[2] = sql.Decimal("99.99")
    end
    uow:commit()
  end
  local uow <close> = orm.UnitOfWork(pool)
  local repository = uow:repository(Record)
  local relation = orm.relation(Record)
  local matched = repository:where(query.conjunction(relation.day:equals(sql.Date(2025, 1, 1)),
    relation.at:between(at, at), relation.instant:equals(instant), relation.amount:less_than(1),
    relation.id:in_list({ id })))
  self:assert_equal(1, #matched)
  local found = matched[1]
  self:assert_equal("0.01", tostring(found.amount))
  if postgresql then
    self:assert_equal(3, found.numbers[1])
    self:assert_equal(2, found.numbers[3])
    self:assert_equal("2000-01-01", tostring(found.days[2]))
    self:assert_equal("99.99", tostring(found.amounts[2]))
  end
  for _, name in ipairs({ "day", "at", "instant", "amount" }) do found[name] = nil end
  uow:commit()
  local reread <close> = orm.UnitOfWork(pool)
  local empty = reread:repository(Record):find(id)
  self:assert_equal(nil, empty.day)
  self:assert_equal(nil, empty.at)
  self:assert_equal(nil, empty.instant)
  self:assert_equal(nil, empty.amount)
end

function tests.booleans_are_read_written_and_queried_as_booleans(self, pool)
  do
    local uow <close> = orm.UnitOfWork(pool)
    new(uow, Switch, { on = true, active = false })
    new(uow, Switch, { on = false })
    new(uow, Toggle, { id = 1 })
    uow:commit()
    pool:with(function(connection)
      connection:execute(query.insert(query.relation("orm_it_switch_toggles"), { "switch_on", "toggle_id" })
        :values({ true, 1 }))
    end)
  end
  do
    local uow <close> = orm.UnitOfWork(pool)
    local switches = uow:repository(Switch)
    local on = switches:find(true)
    self:assert_equal(true, on.on)
    self:assert_equal(false, on.active)
    local off = switches:find_one_by({ on = false })
    self:assert_equal(false, off.on)
    self:assert_equal(nil, off.active)
    self:assert_true(uow:get(Switch, false) == off)
    local relation = orm.relation(Switch)
    self:assert_true(switches:where(relation.active:equals(false))[1] == on)
    self:assert_true(switches:where(relation.on)[1] == on)
    self:assert_true(switches:where(relation.on:in_list({ false }))[1] == off)
    uow:load({ on, off }, "toggles")
    self:assert_equal(1, #on.toggles)
    self:assert_equal(0, #off.toggles)
    self:assert_equal(0, #uow:changes().updates)
    on.active, off.active = true, false
    uow:commit()
  end
  local uow <close> = orm.UnitOfWork(pool)
  local switches = uow:repository(Switch)
  self:assert_equal(true, switches:find(true).active)
  self:assert_equal(false, switches:find(false).active)
end

-- `1.5` and `1.50` are one value of a decimal(12, 2), so they are one identity.
function tests.a_decimal_key_has_one_identity_whatever_its_scale(self, pool)
  local uow <close> = orm.UnitOfWork(pool)
  local added = new(uow, Price, { amount = sql.Decimal("1.5"), label = "a" })
  uow:commit()
  local repository = uow:repository(Price)
  self:assert_true(repository:where(nil)[1] == added)
  self:assert_true(uow:get(Price, sql.Decimal("1.50")) == added)
  self:assert_true(uow:get(Price, sql.Decimal("1.500")) == added)
  added.label = "b"
  uow:commit()
  uow:remove(added)
  uow:commit()
  self:assert_equal(0, count(pool, "orm_it_prices"))
end

function tests.one_to_many_and_many_to_one_load(self, pool)
  local herbert = library(pool)
  local uow <close> = orm.UnitOfWork(pool)
  local author = uow:repository(Author):find_one_by({ name = "Herbert" })
  self:assert_equal(herbert, author.id)
  uow:load(author, "books.author")
  self:assert_equal({ "Dune", "Dune Messiah" }, list(author.books, "title"))
  for _, book in ipairs(author.books) do
    self:assert_true(book.author == author)
    self:assert_true(uow:get(Book, book.id) == book)
  end
end

function tests.many_to_many_loads_both_ways(self, pool)
  library(pool)
  local uow <close> = orm.UnitOfWork(pool)
  local books = uow:repository(Book):all({ order = { orm.relation(Book).id:ascending() }, with = { "tags.books" } })
  self:assert_equal({ "classic", "desert" }, list(books[1].tags, "label"))
  self:assert_equal({ "desert" }, list(books[2].tags, "label"))
  local desert = books[2].tags[1]
  self:assert_equal({ "Dune", "Dune Messiah" }, list(desert.books, "title"))
  for _, book in ipairs(desert.books) do self:assert_true(book == books[book.id]) end
end

function tests.composite_keys_find_update_load_and_remove(self, pool)
  do
    local uow <close> = orm.UnitOfWork(pool)
    -- the seats first: the foreign key orders the writes
    new(uow, Seat, { venue = "north", section_code = 1, number = 1, label = "n1-1" })
    new(uow, Seat, { venue = "north", section_code = 1, number = 2, label = "n1-2" })
    new(uow, Seat, { venue = "north", section_code = 2, number = 1, label = "n2-1" })
    new(uow, Seat, { venue = "south", section_code = 1, number = 1, label = "s1-1" })
    new(uow, Section, { venue = "north", code = 1, title = "one" })
    new(uow, Section, { venue = "north", code = 2, title = "two" })
    new(uow, Section, { venue = "south", code = 1, title = "three" })
    uow:commit()
  end
  local uow <close> = orm.UnitOfWork(pool)
  local seats = uow:repository(Seat)
  local seat = seats:find("north", 1, 2)
  self:assert_equal("n1-2", seat.label)
  self:assert_true(seats:find("north", 1, 2) == seat)
  self:assert_equal(nil, seats:find("south", 2, 1))
  local sections = uow:repository(Section):all({ with = { "seats.section" } })
  self:assert_equal(3, #sections)
  for _, section in ipairs(sections) do
    for _, held in ipairs(section.seats) do
      self:assert_true(held.section == section)
      self:assert_equal(section.code, held.section_code)
      self:assert_equal(section.venue, held.venue)
    end
  end
  self:assert_equal({ "n1-1", "n1-2" }, list(uow:get(Section, "north", 1).seats, "label"))
  seat.label = "changed"
  uow:commit()
  self:assert_equal(1, #seats:find_by({ label = "changed" }))
  self:assert_equal("n1-1", seats:find("north", 1, 1).label)
  -- the section first: the removal order comes from the foreign key
  uow:remove(uow:get(Section, "south", 1))
  uow:remove(seats:find("south", 1, 1))
  uow:commit()
  self:assert_equal(2, count(pool, "orm_it_sections"))
  self:assert_equal(3, count(pool, "orm_it_seats"))
end

function tests.the_identity_map_gives_one_instance_and_keeps_its_changes(self, pool)
  library(pool)
  local uow <close> = orm.UnitOfWork(pool)
  local books = uow:repository(Book)
  local dune = books:find(1)
  dune.title = "unsaved"
  self:assert_true(books:find_one_by({ author_id = dune.author_id, id = 1 }) == dune)
  for _, book in ipairs(books:all()) do
    if book.id == 1 then self:assert_true(book == dune) end
  end
  self:assert_equal("unsaved", dune.title)
  local other <close> = orm.UnitOfWork(pool)
  local again = other:repository(Book):find(1)
  self:assert_false(again == dune)
  self:assert_equal("Dune", again.title)
end

function tests.commit_orders_inserts_by_the_foreign_keys(self, pool)
  local uow <close> = orm.UnitOfWork(pool)
  local author = new(uow, Author, { name = "Austen" })
  uow:commit()
  -- children registered before their parents, across classes and within one
  new(uow, Node, { id = 3, parent_id = 2 })
  new(uow, Node, { id = 2, parent_id = 1 })
  new(uow, Node, { id = 1 })
  new(uow, Book, { id = 7, title = "Emma", author_id = author.id })
  uow:commit()
  self:assert_equal(3, count(pool, "orm_it_nodes"))
  self:assert_equal(1, count(pool, "orm_it_books"))
end

function tests.removals_are_ordered_by_the_foreign_keys(self, pool)
  local herbert = library(pool)
  pool:with(function(connection) connection:execute("DELETE FROM orm_it_book_tags") end)
  do
    local uow <close> = orm.UnitOfWork(pool)
    new(uow, Node, { id = 1 })
    new(uow, Node, { id = 2, parent_id = 1 })
    new(uow, Node, { id = 3, parent_id = 2 })
    uow:commit()
  end
  local uow <close> = orm.UnitOfWork(pool)
  -- parents marked first
  uow:remove(uow:repository(Author):find(herbert))
  for _, book in ipairs(uow:repository(Book):all()) do uow:remove(book) end
  local nodes = uow:repository(Node)
  for id = 1, 3 do uow:remove(nodes:find(id)) end
  uow:commit()
  self:assert_equal(0, count(pool, "orm_it_authors"))
  self:assert_equal(0, count(pool, "orm_it_books"))
  self:assert_equal(0, count(pool, "orm_it_nodes"))
end

-- A child moved to a new parent while the old one is removed: inserts, then updates, then deletes.
function tests.a_child_moves_from_a_removed_parent_to_a_new_one(self, pool)
  local uow <close> = orm.UnitOfWork(pool)
  local old = new(uow, Node, { id = 1 })
  local child = new(uow, Node, { id = 2, parent_id = 1 })
  uow:commit()
  uow:remove(old)
  new(uow, Node, { id = 3 })
  child.parent_id = 3
  uow:commit()
  self:assert_equal(2, count(pool, "orm_it_nodes"))
end

function tests.a_failed_commit_writes_nothing_and_can_be_retried(self, pool)
  local herbert = library(pool)
  local uow <close> = orm.UnitOfWork(pool)
  local books = uow:repository(Book)
  local dune, messiah = books:find(1), books:find(2)
  pool:with(function(connection) connection:execute("DELETE FROM orm_it_book_tags WHERE book_id = 2") end)
  local author = new(uow, Author, { name = "Banks" })
  local duplicate = new(uow, Book, { id = 3, title = "Dune", author_id = herbert })
  dune.title = "renamed"
  uow:remove(messiah)
  local ok, failure = pcall(uow.commit, uow)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(failure, sql.IntegrityViolationError), tostring(failure))
  self:assert_equal("new", uow:state(author))
  self:assert_equal("new", uow:state(duplicate))
  self:assert_equal("removed", uow:state(messiah))
  self:assert_equal(nil, author.id)
  self:assert_equal(1, count(pool, "orm_it_authors"))
  self:assert_equal(2, count(pool, "orm_it_books"))
  duplicate.title = "Dune again"
  uow:commit()
  self:assert_equal("managed", uow:state(author))
  self:assert_true(uow:get(Author, author.id) == author)
  self:assert_equal(2, count(pool, "orm_it_authors"))
  self:assert_equal(2, count(pool, "orm_it_books"))
  local reread <close> = orm.UnitOfWork(pool)
  self:assert_equal("renamed", reread:repository(Book):find(1).title)
end

-- A failed update or delete is rolled back with the inserts before it, and the connection stays usable.
function tests.a_refused_removal_is_rolled_back(self, pool)
  local herbert = library(pool)
  local uow <close> = orm.UnitOfWork(pool)
  local author = uow:repository(Author):find(herbert)
  uow:remove(author)
  new(uow, Node, { id = 1 })
  local ok, failure = pcall(uow.commit, uow)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(failure, sql.IntegrityViolationError), tostring(failure))
  self:assert_equal("removed", uow:state(author))
  self:assert_equal(0, count(pool, "orm_it_nodes"))
  self:assert_equal(2, #uow:repository(Book):all())
end

function tests.limit_and_offset_page_through_an_ordering(self, pool)
  do
    local uow <close> = orm.UnitOfWork(pool)
    for id = 1, 5 do new(uow, Tag, { id = id, label = "t" .. id }) end
    uow:commit()
  end
  local uow <close> = orm.UnitOfWork(pool)
  local tags = uow:repository(Tag)
  local order = { orm.relation(Tag).id:ascending() }
  local function page(options)
    options.order = order
    local ids = {}
    for index, tag in ipairs(tags:all(options)) do ids[index] = tag.id end
    return ids
  end
  self:assert_equal({ 1, 2 }, page({ limit = 2 }))
  self:assert_equal({ 3, 4 }, page({ limit = 2, offset = 2 }))
  self:assert_equal({ 5 }, page({ limit = 2, offset = 4 }))
  self:assert_equal({}, page({ limit = 2, offset = 5 }))
  self:assert_equal({}, page({ limit = 0 }))
  self:assert_equal({ 4, 5 }, page({ offset = 3 }))
end

--- Registers the tests on `case`, named `test_*`.
---@param case table  a `hecate.test` case
---@param options { database: string, driver: string, url_variable: string, require_variable: string }
function M.add(case, options)
  local url = os.getenv(options.url_variable)
  local postgresql = options.database == "postgresql"
  local Record = record_class(postgresql)
  for name, body in pairs(tests) do
    case["test_" .. name] = function(self)
      if not url or url == "" then
        if os.getenv(options.require_variable) == "1" then
          self:fail("no database: set " .. options.url_variable)
        end
        print("SKIP: no database (" .. options.url_variable .. ")")
        return
      end
      local pool = sql.Pool({ driver = require(options.driver).Driver(), url = url, max_size = 4 })
      local ok, failure = pcall(function()
        pool:with(function(connection) create(connection, postgresql) end)
        body(self, pool, { Record = Record, postgresql = postgresql })
      end)
      pool:close()
      if not ok then error(failure, 0) end
    end
  end
end

return M
