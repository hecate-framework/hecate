-- The route module of the covers, under the prefix `/books`: the cover image
-- of a book, uploaded as multipart/form-data and downloaded back.
local hecate = require("hecate")
local http = require("hecate.http")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")

local covers = {}

-- The largest cover, in bytes.
covers.MAX_COVER = 512 * 1024

-- The first bytes of the two image formats the shelf accepts. The client's
-- `Content-Type` and file name are claims; the bytes are the evidence.
local SIGNATURES = {
  { prefix = "\137PNG\r\n\26\n", media_type = "image/png", extension = "png" },
  { prefix = "\255\216\255", media_type = "image/jpeg", extension = "jpg" },
}

--- What the bytes are, by their signature: the media type and the extension
--- to use, or nil.
---@param bytes string
---@return { media_type: string, extension: string }?
function covers.sniff(bytes)
  for _, signature in ipairs(SIGNATURES) do
    if bytes:sub(1, #signature.prefix) == signature.prefix then return signature end
  end
  return nil
end

--- Reads the multipart upload of a cover: a part `cover` with the image and
--- an optional part `alt` with its description.
---@async
---@param request hecate.kernel.Request
---@return string? bytes
---@return string? original_name  the name the client sent, never used as a path
---@return string? alt
local function read_cover(request)
  local reader = request:stream_parts({ max_parts = 4, max_part_size = covers.MAX_COVER })
  local bytes, original_name, alt
  while true do
    local part = reader:next_part()
    if part == nil then break end
    if part.name == "cover" then
      -- `part.filename` is the client's text. Keep the conservative base name
      -- as data, never as a path.
      bytes, original_name = part:read_content(), part:safe_filename()
    elseif part.name == "alt" then
      alt = part:read_content(200)
    end
  end
  return bytes, original_name, alt
end

--- The route module of the covers over a catalogue.
---@param shelf traffic.Store
---@param protect hecate.kernel.Filter  the filter of the routes that write
---@return hecate.kernel.RouteModule
function covers.routes(shelf, protect)
  local routes = hecate.routes("covers", { prefix = "/books" })

  routes:put("/{id}/cover", {
    name = "books.cover.put",
    summary = "Uploads the cover image of a book (multipart/form-data)",
    parameters = { path = { id = schemas.BookId } },
    responses = {
      [201] = schemas.CoverReceipt,
      [404] = hecate.problem.NotFound,
      [415] = hecate.problem.UnsupportedMediaType,
      [422] = hecate.problem.UnprocessableContent,
    },
    filters = { protect },
    action = function(request)
      local id = assert(request.parameters.path).id
      if not shelf.books[id] then return catalogue.find_book(shelf, id) end
      local bytes, original_name, alt = read_cover(request)
      if bytes == nil then
        return hecate.problem.UnprocessableContent({ detail = "The part `cover` is missing." })
      end
      local kind = covers.sniff(bytes)
      if kind == nil then
        return hecate.problem.UnsupportedMediaType({ detail = "The cover must be a PNG or a JPEG image." })
      end
      -- The file name is ours. The name the client sent is only data.
      local cover = {
        book_id = id,
        file = ("cover-%d.%s"):format(id, kind.extension),
        original_name = original_name,
        media_type = kind.media_type,
        size = #bytes,
        alt = alt,
        bytes = bytes,
      }
      catalogue.set_cover(shelf, cover)
      return hecate.respond(201, cover)
    end,
  })

  routes:get("/{id}/cover", {
    name = "books.cover.get",
    summary = "Downloads the cover image of a book",
    parameters = { path = { id = schemas.BookId } },
    responses = { [200] = true, [404] = hecate.problem.NotFound },
    action = function(request)
      local cover = shelf.covers[assert(request.parameters.path).id]
      if cover == nil then
        return hecate.problem.NotFound({ detail = "This book has no cover." })
      end
      return http.Response(200, {
        fields = http.Fields({ ["Content-Type"] = cover.media_type }),
        content = cover.bytes,
      })
    end,
  })

  return routes
end

return covers
