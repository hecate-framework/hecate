-- The application against a real database, named by HECATE_TEST_DATABASE_URL.
-- The tests drop and create its `books` and `authors` relations: give them a
-- database of their own. Without one they are skipped, and they fail when
-- HECATE_REQUIRE_DATABASE=1.
local test = require("hecate.test")
local core = require("hecate.core")
local log = require("hecate.log")
local sql = require("hecate.sql")
local reactor = require("hecate.reactor")
local migration = require("hecate.migration")
local crud = require("crud")
local database = require("crud.database")
local Catalogue = require("crud.catalogue")
local problems = require("crud.problems")
local settings = require("crud.settings")

local T = test.Case("CrudTest")

local URL = os.getenv("HECATE_TEST_DATABASE_URL")
local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local ROOT = here:match("^(.*)/tests/[^/]+$") or "."

local function migrations()
  local directory = ROOT .. "/migrations"
  local found = {}
  for _, entry in ipairs(reactor.fs.list(directory)) do
    local source = reactor.fs.read_file(directory .. "/" .. entry.name)
    found[#found + 1] = migration.from_source(entry.name, source)
  end
  table.sort(found, function(a, b) return a.id < b.id end)
  return found
end

-- An empty schema: every applied migration is rolled back, then applied.
local function migrate()
  local pool = database.pool(URL --[[@as string]], 1)
  pool:with(function(connection)
    local migrator = migration.Migrator({
      connection = connection,
      migrations = migrations(),
    })
    migrator:rollback({ steps = #migrations() })
    migrator:apply()
  end)
  pool:close()
end

-- Gives `body` a client of the application over an empty database, and the
-- records of the log.
local function with_client(self, body)
  if not URL then
    if os.getenv("HECATE_REQUIRE_DATABASE") == "1" then
      self:fail("no database: set HECATE_TEST_DATABASE_URL")
    end
    print("SKIP: no database (HECATE_TEST_DATABASE_URL)")
    return
  end
  migrate()
  local sink = log.MemorySink()
  local logger = log.Logger({ sinks = { sink }, severity = "debug" })
  log.set_default(logger)
  local configuration = settings.load({
    directory = ROOT .. "/config",
    getenv = function(name)
      if name == "HECATE_ENV" then return "test" end
      if name == "HECATE_DATABASE__URL" then return URL end
    end,
  })
  local client, app = test.boot(crud.options({
    configuration = configuration,
    logger = logger,
  }))
  body(client, sink)
  app.container:close()
  log.set_default(nil)
end

local DUNE = { title = "Dune", isbn = "9780441172719", published = 1965 }

local function add_herbert(client)
  local body = { name = "Frank Herbert", books = { DUNE } }
  return client:post("/authors", { json = body })
end

function T:test_an_author_and_their_books_are_written_together()
  with_client(self, function(client)
    local added = add_herbert(client)
    self:assert_equal(201, added.status)
    local id = added:read_json().id
    local shown = client:get("/authors/" .. id):read_json()
    self:assert_equal("Frank Herbert", shown.name)
    self:assert_equal("Dune", shown.books[1].title)
  end)
end

function T:test_a_refused_book_leaves_nothing_of_the_request()
  with_client(self, function(client)
    local first = add_herbert(client):read_json()
    local again = client:post("/authors", {
      json = { name = "Another", books = { DUNE } },
    })
    self:assert_equal(409, again.status)
    self:assert_equal(404, client:get("/authors/" .. (first.id + 1)).status)
  end)
end

function T:test_a_book_is_added_changed_and_removed()
  with_client(self, function(client)
    local author = add_herbert(client):read_json()
    local added = client:post("/books", { json = {
      title = "Dune Messiah", isbn = "9780441172696", published = 1969,
      author_id = author.id,
    } })
    self:assert_equal(201, added.status)
    local id = added:read_json().id
    local changed = client:patch("/books/" .. id,
      { json = { published = 1970 } })
    self:assert_equal(1970, changed:read_json().published)
    self:assert_equal("Dune Messiah", changed:read_json().title)
    self:assert_equal(204, client:delete("/books/" .. id).status)
    self:assert_equal(404, client:get("/books/" .. id).status)
  end)
end

function T:test_the_books_are_listed_one_page_at_a_time()
  with_client(self, function(client)
    local author = add_herbert(client):read_json()
    client:post("/books", { json = {
      title = "Dune Messiah", isbn = "9780441172696", published = 1969,
      author_id = author.id,
    } })
    local first = client:get("/books?limit=1"):read_json()
    local second = client:get("/books?limit=1&offset=1"):read_json()
    self:assert_equal("Dune", first[1].title)
    self:assert_equal("Dune Messiah", second[1].title)
  end)
end

function T:test_an_unknown_author_is_refused()
  with_client(self, function(client)
    local refused = client:post("/books", { json = {
      title = "Emma", isbn = "9780141439587", published = 1815,
      author_id = 99,
    } })
    self:assert_equal(422, refused.status)
  end)
end

function T:test_the_statements_of_a_repository_are_logged_without_values()
  with_client(self, function(client, sink)
    add_herbert(client)
    sink:clear()
    client:get("/books")
    local statements = {}
    for _, record in ipairs(sink:records()) do
      if record.message == "sql.query" then
        statements[#statements + 1] = record.fields.statement
      end
    end
    self:assert_match("SELECT .*books", table.concat(statements, "\n"))
  end)
end

-- No database needed: the fake driver answers the refusal of the constraint.
local function refused_book(sqlstate)
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  driver:respond('FROM "authors"', sql.ResultSet({
    columns = { { name = "id" }, { name = "name" } },
    rows = { { 1, "Frank Herbert" } },
  }))
  driver:respond("^INSERT", sql.error_from_sqlstate(sqlstate))
  local pool = sql.Pool({
    driver = driver --[[@as hecate.sql.Driver]],
    url = "fake://",
  })
  local new = { title = "Dune", isbn = "x", published = 1965, author_id = 1 }
  local catalogue = Catalogue(pool)
  local _, failure = pcall(catalogue.add_book, catalogue, new)
  pool:close()
  return failure
end

function T:test_only_a_unique_violation_is_a_duplicate_isbn()
  local unique = refused_book("23505")
  self:assert_true(core.is_instance_of(unique, problems.DuplicateIsbn))
  local foreign = refused_book("23503")
  self:assert_true(core.is_instance_of(foreign, sql.IntegrityViolationError))
end

return T
