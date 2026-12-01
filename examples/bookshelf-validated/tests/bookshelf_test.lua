-- `hecate test` runs this file with `hecate.test`. The first lines let other
-- runners that offer the same case API run it too.
local harness_ok, harness = pcall(require, "harness.test")
local test = harness_ok and harness or require("hecate.test")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")

local T = test.Case("BookshelfTest")

local DUNE = { title = "Dune", isbn = "9780441172719", author_id = 1, year = 1965 }

--- Boots the application over a new, empty catalogue and gives `body` a
--- client that sends requests to it without opening a socket, after adding
--- the author of Dune. `hecate test` runs each test in a reactor already;
--- another runner may not.
local function with_client(body)
  local function run()
    local client = require("hecate.test").boot({ routes = bookshelf.routes() })
    client:post("/authors", { json = { name = "Frank Herbert" } })
    body(client)
  end
  if harness_ok then return reactor.run(run) end
  return run()
end

--- The `pointer` and `code` of each entry of the `errors` of a 422 answer.
local function entries(response)
  local list = {}
  for _, entry in ipairs(response:read_json().errors) do
    list[#list + 1] = entry.pointer .. " " .. entry.code
  end
  return list
end

function T:test_a_valid_book_is_added_and_shown()
  with_client(function(client)
    local added = client:post("/books", { json = DUNE })
    self:assert_equal(201, added.status)
    self:assert_equal(1, added:read_json().id)
    local shown = client:get("/books/1"):read_json()
    self:assert_equal("Dune", shown.title)
    self:assert_equal(1965, shown.year)
  end)
end

function T:test_the_year_is_optional()
  with_client(function(client)
    local response = client:post("/books", {
      json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
    })
    self:assert_equal(201, response.status)
    self:assert_nil(response:read_json().year)
  end)
end

function T:test_every_violation_is_reported_with_its_pointer()
  with_client(function(client)
    local response = client:post("/books", {
      json = { title = "", isbn = "12345", author_id = 1, year = 1200 },
    })
    self:assert_equal(422, response.status)
    self:assert_equal("application/problem+json", response.fields:get("Content-Type"))
    self:assert_equal(4, #entries(response))
    self:assert_equal("/isbn min_length", entries(response)[1])
    self:assert_equal("/isbn pattern", entries(response)[2])
    self:assert_equal("/title min_length", entries(response)[3])
    self:assert_equal("/year minimum", entries(response)[4])
  end)
end

function T:test_a_property_nobody_declared_is_refused()
  with_client(function(client)
    local response = client:post("/books", { json = { title = "Dune", extra = true } })
    self:assert_equal(422, response.status)
    local found = {}
    for _, entry in ipairs(entries(response)) do found[entry] = true end
    self:assert_true(found["/extra additional_properties"])
    self:assert_true(found["/isbn required"])
  end)
end

function T:test_the_list_can_be_filtered_by_year_and_limited()
  with_client(function(client)
    client:post("/books", { json = DUNE })
    client:post("/books", { json = { title = "Emma", isbn = "9780141439587", author_id = 1, year = 1815 } })
    self:assert_equal(2, #client:get("/books"):read_json())
    local recent = client:get("/books?from_year=1900"):read_json()
    self:assert_equal(1, #recent)
    self:assert_equal("Dune", recent[1].title)
    self:assert_equal(1, #client:get("/books?limit=1"):read_json())
    self:assert_equal(0, #client:get("/books?author_id=2"):read_json())
  end)
end

function T:test_a_query_that_breaks_the_declaration_is_a_422_with_the_source()
  with_client(function(client)
    local bad = client:get("/books?from_year=abc")
    self:assert_equal(422, bad.status)
    self:assert_equal("query", bad:read_json().errors[1].source)
    self:assert_equal("/from_year coercion", entries(bad)[1])
    self:assert_equal("/limit minimum", entries(client:get("/books?limit=0"))[1])
    self:assert_equal("/colour additional_properties", entries(client:get("/books?colour=red"))[1])
  end)
end

function T:test_an_unknown_book_is_a_404_problem()
  with_client(function(client)
    local response = client:get("/books/42")
    self:assert_equal(404, response.status)
    local problem = response:read_json()
    self:assert_equal("Not Found", problem.title)
    self:assert_equal(42, problem.id)
  end)
end

function T:test_a_duplicate_isbn_is_a_409_problem()
  with_client(function(client)
    client:post("/books", { json = DUNE })
    local response = client:post("/books", { json = DUNE })
    self:assert_equal(409, response.status)
    self:assert_equal("application/problem+json", response.fields:get("Content-Type"))
    local problem = response:read_json()
    self:assert_equal("https://bookshelf.example/problems/duplicate-isbn", problem.type)
    self:assert_equal("Duplicate ISBN", problem.title)
    self:assert_equal("9780441172719", problem.isbn)
    self:assert_equal(1, #client:get("/books"):read_json())
  end)
end

function T:test_a_book_of_an_unknown_author_is_a_422_problem()
  with_client(function(client)
    local response = client:post("/books", { json = { title = "Emma", isbn = "9780141439587", author_id = 7 } })
    self:assert_equal(422, response.status)
    local problem = response:read_json()
    self:assert_equal("Unknown author", problem.title)
    self:assert_equal(7, problem.author_id)
    self:assert_equal(0, #client:get("/books"):read_json())
  end)
end

function T:test_authors_are_added_and_listed()
  with_client(function(client)
    local added = client:post("/authors", { json = { name = "Jane Austen" } })
    self:assert_equal(201, added.status)
    self:assert_equal(2, added:read_json().id)
    self:assert_equal(2, #client:get("/authors"):read_json())
    self:assert_equal(422, client:post("/authors", { json = { name = "" } }).status)
  end)
end

return T
