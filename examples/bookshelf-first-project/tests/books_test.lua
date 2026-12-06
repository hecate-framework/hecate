-- `hecate test` runs this file with `hecate.test`. The first lines let other
-- runners that offer the same case API run it too.
local harness_ok, harness = pcall(require, "harness.test")
local test = harness_ok and harness or require("hecate.test")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")

local T = test.Case("BooksTest")

--- Boots the application over a new, empty store and gives `body` a client
--- that sends requests to it without opening a socket. `hecate test` runs
--- each test in a reactor already; another runner may not.
local function with_client(body)
  local function run()
    body((require("hecate.test").boot({ routes = bookshelf.routes() })))
  end
  if harness_ok then return reactor.run(run) end
  return run()
end

function T:test_the_health_check_answers_ok()
  with_client(function(client)
    local response = client:get("/health")
    self:assert_equal(200, response.status)
    self:assert_equal("ok", response:read_json().status)
  end)
end

function T:test_a_book_is_added_then_shown_and_listed()
  with_client(function(client)
    local added = client:post("/books", { json = { title = "Dune", author = "Frank Herbert" } })
    self:assert_equal(201, added.status)
    self:assert_equal(1, added:read_json().id)
    local shown = client:get("/books/1"):read_json()
    self:assert_equal("Dune", shown.title)
    self:assert_equal("Frank Herbert", shown.author)
    self:assert_equal(1, #client:get("/books"):read_json())
  end)
end

function T:test_an_unknown_book_is_a_404_problem()
  with_client(function(client)
    local response = client:get("/books/99")
    self:assert_equal(404, response.status)
    self:assert_equal("application/problem+json", response.fields:get("Content-Type"))
  end)
end

function T:test_a_book_without_an_author_is_a_422_problem()
  with_client(function(client)
    local response = client:post("/books", { json = { title = "Dune" } })
    self:assert_equal(422, response.status)
    self:assert_equal("/author", response:read_json().errors[1].pointer)
  end)
end

return T
