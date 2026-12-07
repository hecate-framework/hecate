-- `hecate test` runs this file with `hecate.test`. The first lines let other
-- runners that offer the same case API run it too.
local harness_ok, harness = pcall(require, "harness.test")
local test = harness_ok and harness or require("hecate.test")
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local bookshelf = require("bookshelf")
local transfer = require("bookshelf.transfer")
local lines = require("bookshelf.lines")
local Enrichment = require("bookshelf.enrichment")
local fake_lookup = require("bookshelf.fake_lookup")

local T = test.Case("TrafficTest")

local BEARER = { Authorization = "Bearer s3cret" }
local PNG = "\137PNG\r\n\26\n" .. ("\0"):rep(8)

--- Boots the application and gives `body` a client with one author and one
--- book on the shelf. `hecate test` runs each test in a reactor already;
--- another runner may not.
local function with_client(body)
  local function run()
    local client, application = require("hecate.test").boot(bookshelf.options())
    client:post("/authors", { json = { name = "Frank Herbert" }, fields = BEARER })
    client:post("/books", {
      json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
      fields = BEARER,
    })
    body(client, application)
  end
  if harness_ok then return reactor.run(run) end
  return run()
end

function T:test_a_static_route_wins_over_a_parameter()
  with_client(function(client, application)
    local router = assert(application.router)
    self:assert_equal("books.export", router:match("GET", "/books/export").route.name)
    self:assert_equal("books.show", router:match("GET", "/books/7").route.name)
    self:assert_equal(405, router:match("DELETE", "/books/7").status)
    self:assert_equal("/authors/2/books", router:url_for("authors.books", { id = 2 }))
    self:assert_equal(404, client:get("/shelves").status)
  end)
end

function T:test_the_books_of_an_author_are_a_nested_resource()
  with_client(function(client)
    self:assert_equal(1, #client:get("/authors/1/books"):read_json())
    self:assert_equal(404, client:get("/authors/9/books").status)
  end)
end

function T:test_writing_needs_a_known_token()
  with_client(function(client)
    local refused = client:post("/authors", { json = { name = "X" } })
    self:assert_equal(401, refused.status)
    self:assert_equal('Bearer realm="bookshelf"', refused.fields:get("WWW-Authenticate"))
    self:assert_equal(401, client:post("/authors", {
      json = { name = "X" }, fields = { Authorization = "Bearer nope" },
    }).status)
    self:assert_equal(200, client:get("/authors").status)
  end)
end

function T:test_cors_answers_the_preflight_and_only_for_the_allowed_origin()
  with_client(function(client)
    local origin = "https://shelf.example"
    local preflight = client:options("/books", {
      fields = { Origin = origin, ["Access-Control-Request-Method"] = "POST" },
    })
    self:assert_equal(204, preflight.status)
    self:assert_equal(origin, preflight.fields:get("Access-Control-Allow-Origin"))
    local stranger = client:get("/books", { fields = { Origin = "https://evil.example" } })
    self:assert_nil(stranger.fields:get("Access-Control-Allow-Origin"))
  end)
end

function T:test_a_form_creates_an_author()
  with_client(function(client)
    local fields = { Authorization = BEARER.Authorization, ["Content-Type"] = "application/x-www-form-urlencoded" }
    local created = client:post("/authors/form", { content = "name=Jane+Austen", fields = fields })
    self:assert_equal(201, created.status)
    self:assert_equal("Jane Austen", created:read_json().name)
    self:assert_equal(422, client:post("/authors/form", { content = "other=1", fields = fields }).status)
  end)
end

--- Uploads `parts` as the cover of book 1.
local function upload(client, parts)
  local content, content_type = http.multipart.build(parts)
  return client:put("/books/1/cover", {
    content = content,
    fields = { Authorization = BEARER.Authorization, ["Content-Type"] = content_type },
  })
end

function T:test_a_cover_is_kept_under_a_name_the_application_chose()
  with_client(function(client)
    local response = upload(client, {
      { name = "cover", filename = "..\\..\\evil.png", content_type = "text/plain", content = PNG },
    })
    self:assert_equal(201, response.status)
    local receipt = response:read_json()
    self:assert_equal("cover-1.png", receipt.file)
    self:assert_equal("evil.png", receipt.original_name)
    self:assert_equal("image/png", receipt.media_type)
    self:assert_equal(#PNG, #client:get("/books/1/cover"):read_content())
  end)
end

function T:test_a_cover_that_is_not_an_image_is_refused()
  with_client(function(client)
    local response = upload(client, { { name = "cover", filename = "a.png", content = "hello" } })
    self:assert_equal(415, response.status)
    self:assert_equal(404, client:get("/books/1/cover").status)
  end)
end

function T:test_an_import_reports_each_bad_line_and_keeps_the_good_ones()
  with_client(function(client)
    local text = '{"title":"Emma","isbn":"9780141439587","author_id":1}\nnot json\n\n'
      .. '{"title":"Dune","isbn":"9780441172719","author_id":1}\n'
    local response = client:post("/books/import", { content = text, fields = BEARER })
    local report = response:read_json()
    self:assert_equal(1, report.imported)
    self:assert_equal(2, #report.rejected)
    self:assert_equal(2, report.rejected[1].line)
    self:assert_equal(4, report.rejected[2].line)
  end)
end

function T:test_lines_are_found_whatever_the_chunks()
  local function stream(chunks)
    local index = 0
    return { read = function() index = index + 1 return chunks[index] end }
  end
  local found = {}
  for number, line in lines.each(stream({ "a\r", "\nb", "c\n\nd" }), 10) do
    found[#found + 1] = number .. "=" .. line
  end
  self:assert_equal("1=a 2=bc 3= 4=d", table.concat(found, " "))
  local ok, err = pcall(function()
    for _ in lines.each(stream({ ("x"):rep(20) }), transfer.MAX_LINE // 400) do end
  end)
  self:assert_false(ok)
  self:assert_equal(413, (err --[[@as table]]).status)
end

function T:test_the_export_is_one_json_object_per_line()
  with_client(function(client)
    local response = client:get("/books/export")
    self:assert_equal("application/x-ndjson", response.fields:get("Content-Type"))
    local written = {}
    response.content(function(chunk) written[#written + 1] = chunk end, function() end)
    self:assert_equal(1, #written)
    self:assert_equal("\n", written[1]:sub(-1))
  end)
end

function T:test_the_lookup_service_failures_become_reasons()
  local function in_reactor(body)
    if harness_ok then return reactor.run(body) end
    return body()
  end
  in_reactor(function()
    local fake = fake_lookup.start()
    local client <close> = http.Client()
    local enrichment = Enrichment(client, { url = fake.url, timeout = 0.2 })
    self:assert_equal(412, enrichment:lookup(fake_lookup.DUNE).pages)
    self:assert_equal(474, enrichment:lookup(fake_lookup.EMMA).pages)
    local _, unknown = enrichment:lookup("9780000000009")
    self:assert_equal("unknown", unknown)
    local _, slow = enrichment:lookup(fake_lookup.SLOW)
    self:assert_equal("timeout", slow)
    local _, broken = enrichment:lookup(fake_lookup.BROKEN)
    self:assert_equal("unavailable", broken)
    local _, garbled = enrichment:lookup(fake_lookup.GARBLED)
    self:assert_equal("bad_answer", garbled)
    fake.stop()
    local _, gone = enrichment:lookup(fake_lookup.DUNE)
    self:assert_equal("unreachable", gone)
  end)
end

function T:test_a_slow_lookup_service_is_a_504_and_a_failing_one_a_502()
  with_client(function(client)
    local function with_lookup(lookup, expected)
      local replaced = require("hecate.test").boot(bookshelf.options(), {
        { key = "enrichment", value = { lookup = lookup } },
      })
      replaced:post("/authors", { json = { name = "A" }, fields = BEARER })
      replaced:post("/books", {
        json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
        fields = BEARER,
      })
      self:assert_equal(expected, replaced:get("/books/1/details").status)
    end
    with_lookup(function() return nil, "timeout" end, 504)
    with_lookup(function() return nil, "unavailable" end, 502)
    with_lookup(function() return nil, "unknown" end, 200)
    self:assert_equal(404, client:get("/books/9/details").status)
  end)
end

return T
