-- `hecate test` runs this file with `hecate.test`. The first lines let other
-- runners that offer the same case API run it too.
local harness_ok, harness = pcall(require, "harness.test")
local test = harness_ok and harness or require("hecate.test")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

local T = test.Case("BookshelfTest")

-- The directory of the files of configuration. `hecate test` runs from the
-- project directory, where the default `config` is right; another runner may
-- start elsewhere.
local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local config_directory = (here:match("^(.*)/tests/[^/]+$") or ".") .. "/config"

local DUNE = { title = "Dune", isbn = "9780441172719", author_id = 1, year = 1965 }

--- The configuration of the `test` environment, with some variables of the
--- process environment replaced.
---@param variables? table<string, string>
local function configuration_of(variables)
  local environment = { HECATE_ENV = "test" }
  for name, value in pairs(variables or {}) do environment[name] = value end
  return settings.load({ directory = config_directory, getenv = function(name) return environment[name] end })
end

--- Boots the application over a new, empty catalogue and gives `body` a
--- client that sends requests to it without opening a socket, after adding
--- the author of Dune. `hecate test` runs each test in a reactor already;
--- another runner may not.
local function with_client(body, variables, logger)
  local function run()
    logger = logger or log.Logger({ sinks = { log.MemorySink() } })
    log.set_default(logger)
    local options = bookshelf.options({ configuration = configuration_of(variables), logger = logger })
    local client = require("hecate.test").boot(options)
    client:post("/authors", { json = { name = "Frank Herbert" } })
    body(client, logger)
  end
  if harness_ok then return reactor.run(run) end
  return run()
end

function T:test_a_valid_book_is_added_and_shown()
  with_client(function(client)
    local added = client:post("/books", { json = DUNE })
    self:assert_equal(201, added.status)
    self:assert_equal(1, added:read_json().id)
    self:assert_equal("Dune", client:get("/books/1"):read_json().title)
  end)
end

function T:test_the_rules_of_the_schemas_still_apply()
  with_client(function(client)
    local response = client:post("/books", {
      json = { title = "", isbn = "12345", author_id = 1, year = 1200 },
    })
    self:assert_equal(422, response.status)
    self:assert_equal(4, #response:read_json().errors)
    self:assert_equal(409, (function()
      client:post("/books", { json = DUNE })
      return client:post("/books", { json = DUNE }).status
    end)())
  end)
end

function T:test_the_health_check_names_the_shelf_of_the_configuration()
  with_client(function(client)
    self:assert_equal("Bookshelf", client:get("/health"):read_json().shelf)
  end)
  with_client(function(client)
    self:assert_equal("Town library", client:get("/health"):read_json().shelf)
  end, { HECATE_SHELF__NAME = "Town library" })
end

function T:test_the_default_limit_is_a_setting_and_the_client_can_override_it()
  with_client(function(client)
    client:post("/books", { json = DUNE })
    client:post("/books", { json = { title = "Emma", isbn = "9780141439587", author_id = 1 } })
    self:assert_equal(1, #client:get("/books"):read_json())
    self:assert_equal(2, #client:get("/books?limit=2"):read_json())
  end, { HECATE_SHELF__DEFAULT_LIMIT = "1" })
end

function T:test_a_setting_that_breaks_its_schema_fails_the_load()
  local too_small = { HECATE_SHELF__DEFAULT_LIMIT = "0" }
  local ok, failure = pcall(configuration_of --[[@as function]], too_small)
  self:assert_false(ok)
  local violations = failure.context.violations
  self:assert_equal("shelf.default_limit", violations[1].path)
  self:assert_equal("minimum", violations[1].code)
end

function T:test_the_production_configuration_needs_its_password_from_outside()
  local function production(variables)
    local environment = { HECATE_ENV = "production" }
    for name, value in pairs(variables) do environment[name] = value end
    return settings.load({ directory = config_directory, getenv = function(name) return environment[name] end })
  end
  local ok, failure = pcall(production --[[@as function]], {})
  self:assert_false(ok)
  local violations = failure.context.violations
  self:assert_equal("database.password", violations[1].path)
  local configuration = production({ HECATE_DATABASE__PASSWORD = "s3cr3t" })
  self:assert_equal("db.internal", configuration:get("database.host"))
  self:assert_equal("[redacted]", tostring(configuration:get("database.password")))
  self:assert_equal("s3cr3t", configuration:get("database.password"):reveal())
  self:assert_nil(configuration:describe():find("s3cr3t", 1, true))
end

function T:test_a_secret_file_gives_the_password()
  local files = { ["/run/secrets/HECATE_DATABASE__PASSWORD"] = "from-a-file\n" }
  local configuration = settings.load({
    directory = config_directory,
    getenv = function(name) return name == "HECATE_ENV" and "production" or nil end,
    secrets_directory = "/run/secrets",
    read_file = function(path)
      if files[path] then return files[path] end
      local file = io.open(path, "rb")
      if not file then return nil, "no such file", true end
      local text = file:read("a")
      file:close()
      return text
    end,
  })
  self:assert_equal("from-a-file", configuration:get("database.password"):reveal())
end

function T:test_the_book_added_record_carries_the_request_id()
  local sink = log.MemorySink()
  with_client(function(client)
    client:post("/books", { json = DUNE, fields = { ["X-Request-Id"] = "req-7" } })
    local record = sink:records()[1]
    self:assert_equal("book added", record.message)
    self:assert_equal("req-7", record.context.request_id)
    self:assert_equal(1, record.fields.book_id)
  end, nil, log.Logger({ sinks = { sink } }))
end

function T:test_a_request_without_an_id_gets_one_of_the_process()
  local sink = log.MemorySink()
  with_client(function(client)
    client:post("/books", { json = DUNE })
    self:assert_equal("r-2", sink:records()[1].context.request_id)
  end, nil, log.Logger({ sinks = { sink } }))
end

return T
