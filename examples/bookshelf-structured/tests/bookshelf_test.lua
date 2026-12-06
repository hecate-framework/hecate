-- `hecate test` runs this file with `hecate.test`. The first lines let other
-- runners that offer the same case API run it too.
local harness_ok, harness = pcall(require, "harness.test")
local test = harness_ok and harness or require("hecate.test")
local hecate = require("hecate")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

local T = test.Case("BookshelfTest")

local DUNE = { title = "Dune", isbn = "9780441172719", author_id = 1, year = 1965 }

-- The directory of the files of configuration. `hecate test` runs from the
-- project directory, where the default `config` is right; another runner may
-- start elsewhere.
local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local config_directory = (here:match("^(.*)/tests/[^/]+$") or ".") .. "/config"

--- The configuration of the `test` environment, with some variables of the
--- process environment replaced.
---@param variables? table<string, string>
local function configuration_of(variables)
  local environment = { HECATE_ENV = "test" }
  for name, value in pairs(variables or {}) do environment[name] = value end
  return settings.load({ directory = config_directory, getenv = function(name) return environment[name] end })
end

--- Boots the application and gives `body` a client that sends requests to it
--- without opening a socket, after adding the author of Dune. `overrides`
--- replace services. `hecate test` runs each test in a reactor already;
--- another runner may not.
local function with_client(body, variables, overrides)
  local function run()
    local logger = log.Logger({ sinks = { log.MemorySink() } })
    log.set_default(logger)
    local options = bookshelf.options({
      configuration = configuration_of(variables),
      logger = logger,
      openapi = { info = { title = "bookshelf", version = "0.1.0" } },
    })
    local client, app = require("hecate.test").boot(options, overrides)
    client:post("/authors", { json = { name = "Frank Herbert" } })
    body(client, app)
  end
  if harness_ok then return reactor.run(run) end
  return run()
end

function T:test_a_book_is_added_shown_and_listed()
  with_client(function(client)
    local added = client:post("/books", { json = DUNE })
    self:assert_equal(201, added.status)
    self:assert_equal("Dune", client:get("/books/1"):read_json().title)
    self:assert_equal(1, #client:get("/books"):read_json())
  end)
end

function T:test_the_rules_of_the_domain_are_answered_as_problems()
  with_client(function(client)
    client:post("/books", { json = DUNE })
    local duplicate = client:post("/books", { json = DUNE })
    self:assert_equal(409, duplicate.status)
    self:assert_equal("Duplicate ISBN", duplicate:read_json().title)
    local stranger = client:post("/books", { json = { title = "Emma", isbn = "9780141439587", author_id = 7 } })
    self:assert_equal(422, stranger.status)
    self:assert_equal("Unknown author", stranger:read_json().title)
    self:assert_equal(404, client:get("/books/42").status)
  end)
end

function T:test_the_default_limit_is_a_service_and_the_client_can_override_it()
  with_client(function(client)
    client:post("/books", { json = DUNE })
    client:post("/books", { json = { title = "Emma", isbn = "9780141439587", author_id = 1 } })
    self:assert_equal(1, #client:get("/books"):read_json())
    self:assert_equal(2, #client:get("/books?limit=2"):read_json())
  end, { HECATE_SHELF__DEFAULT_LIMIT = "1" })
end

function T:test_the_statistics_count_the_catalogue_they_share_with_the_books()
  with_client(function(client)
    client:post("/authors", { json = { name = "Jane Austen" } })
    client:post("/books", { json = DUNE })
    local statistics = client:get("/statistics"):read_json()
    self:assert_equal(2, statistics.authors)
    self:assert_equal(1, statistics.books)
    self:assert_equal(1, statistics.per_author[1].books)
    self:assert_equal(0, statistics.per_author[2].books)
  end)
end

function T:test_a_fake_replaces_the_catalogue_by_its_binding_name()
  local fake = {
    find_book = function() return hecate.problem.Gone({ detail = "Withdrawn." }) end,
  }
  with_client(function(client)
    local response = client:get("/books/1")
    self:assert_equal(410, response.status)
    self:assert_equal("Withdrawn.", response:read_json().detail)
  end, nil, { { key = "catalogue", value = fake } })
end

function T:test_a_module_that_needs_another_is_refused_without_it()
  local statistics = require("bookshelf.statistics")
  local app = hecate.Application({ modules = { statistics } })
  local ok, failure = pcall(app.boot --[[@as function]], app)
  self:assert_false(ok)
  self:assert_equal("missing_dependency", failure.context.reason)
end

function T:test_the_contract_lists_every_route_with_its_tag()
  with_client(function(_, app)
    local json = require("hecate.json")
    local contract = json.decode(app:contract())
    self:assert_equal("authors", contract.paths["/authors"].get.tags[1])
    self:assert_equal("operations", contract.paths["/health"].get.tags[1])
    self:assert_equal("statistics.show", contract.paths["/statistics"].get.operationId)
  end, nil)
end

return T
