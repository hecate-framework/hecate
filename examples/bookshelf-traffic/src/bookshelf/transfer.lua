-- The route module of the transfers, under the prefix `/books`: the whole
-- catalogue streamed out as JSON lines, and streamed in.
local hecate = require("hecate")
local http = require("hecate.http")
local json = require("hecate.json")
local catalogue = require("bookshelf.catalogue")
local lines = require("bookshelf.lines")
local schemas = require("bookshelf.schemas")

local transfer = {}

-- The longest line an import accepts, in bytes.
transfer.MAX_LINE = 4096

--- The streamed export: one JSON object per line (NDJSON), written as the
--- books are read, so the response is never built in memory.
---@param shelf traffic.Store
---@return hecate.http.Response
local function export(shelf)
  return http.Response(200, {
    fields = http.Fields({ ["Content-Type"] = "application/x-ndjson" }),
    content = function(write)
      for _, book in ipairs(shelf.books) do
        write(json.encode(schemas.Book:represent(book), { canonical = true }) .. "\n")
      end
    end,
  })
end

--- Reads an import: one JSON object per line, each validated like a book
--- added with `POST /books`. A bad line is reported with its number and does
--- not stop the others.
---@async
---@param shelf traffic.Store
---@param request hecate.kernel.Request
---@return { imported: integer, rejected: { line: integer, reason: string }[] }
local function import(shelf, request)
  local report = { imported = 0, rejected = {} }
  local function reject(number, reason)
    report.rejected[#report.rejected + 1] = { line = number, reason = reason }
  end
  for number, line in lines.each(request:stream_content(), transfer.MAX_LINE) do
    local decoded, value = pcall(json.decode, line)
    if line == "" then
      -- A blank line is skipped.
    elseif not decoded then
      reject(number, "not JSON: " .. tostring(value.context.reason) .. " at column " .. value.context.column)
    else
      local ok, built = schemas.NewBook:build(value)
      if not ok then
        local first = assert(built)[1]
        reject(number, first.path .. " " .. first.code)
      else
        local added, failure = pcall(catalogue.add_book, shelf, built)
        if added then
          report.imported = report.imported + 1
        else
          reject(number, tostring(failure.title))
        end
      end
    end
  end
  return report
end

--- The route module of the transfers over a catalogue.
---@param shelf traffic.Store
---@param protect hecate.kernel.Filter  the filter of the routes that write
---@return hecate.kernel.RouteModule
function transfer.routes(shelf, protect)
  local routes = hecate.routes("transfer", { prefix = "/books" })

  -- `/books/export` is a literal segment: it wins over `/books/{id}`.
  routes:get("/export", {
    name = "books.export",
    summary = "Streams the whole catalogue, one JSON object per line",
    responses = { [200] = true },
    action = function() return export(shelf) end,
  })

  routes:post("/import", {
    name = "books.import",
    summary = "Imports books from a stream of JSON lines",
    responses = {
      [200] = schemas.ImportReport,
      [413] = hecate.problem.ContentTooLarge,
    },
    filters = { protect },
    action = function(request) return import(shelf, request) end,
  })

  return routes
end

return transfer
