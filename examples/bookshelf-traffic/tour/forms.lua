-- Forms and uploads: an author from an HTML form, and the cover of a book
-- from a multipart upload. Run it from the project directory:
-- `hecate run tour/forms.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

local PNG = "\137PNG\r\n\26\n" .. ("\0"):rep(32)

reactor.run(function()
  local client = test.boot(bookshelf.options())
  local bearer = { Authorization = "Bearer s3cret" }

  -- An HTML form arrives as `name=value` pairs joined by `&`.
  local body = http.form.encode_urlencoded({ { "name", "Ursula K. Le Guin" } })
  print(body)
  -- Prints: name=Ursula+K.+Le+Guin
  local form_fields = {
    Authorization = bearer.Authorization,
    ["Content-Type"] = "application/x-www-form-urlencoded",
  }
  local author = client:post("/authors/form", { content = body, fields = form_fields })
  print(author.status, pretty(author:read_json()))
  -- Prints: 201	{
  --   "id": 1,
  --   "name": "Ursula K. Le Guin"
  -- }

  -- The parser is strict: a broken percent sequence is a 400, and JSON sent
  -- to a form route is a 415. Neither answer echoes what was sent.
  local broken = client:post("/authors/form", { content = "name=%zz", fields = form_fields })
  print(broken.status, broken:read_json().title)
  -- Prints: 400	Bad Request
  local wrong = client:post("/authors/form", { json = { name = "X" }, fields = bearer })
  print(wrong.status, wrong:read_json().title)
  -- Prints: 415	Unsupported Media Type

  -- A book to attach a cover to.
  client:post("/books", {
    json = { title = "The Dispossessed", isbn = "9780061054884", author_id = 1 },
    fields = bearer,
  })

  -- A multipart message: a file part with a hostile file name, and a text
  -- part. `build` returns the content and the `Content-Type` with the boundary.
  local function upload(id, parts)
    local content, content_type = http.multipart.build(parts)
    ---@cast content string
    return client:put("/books/" .. id .. "/cover", {
      content = content,
      fields = { Authorization = bearer.Authorization, ["Content-Type"] = content_type },
    })
  end
  local stored = upload(1, {
    { name = "alt", content = "A grey cover with a lantern" },
    { name = "cover", filename = "../../etc/passwd.png", content_type = "image/png", content = PNG },
  })
  print(stored.status, pretty(stored:read_json()))
  -- Prints: 201	{
  --   "alt": "A grey cover with a lantern",
  --   "book_id": 1,
  --   "file": "cover-1.png",
  --   "media_type": "image/png",
  --   "original_name": "passwd.png",
  --   "size": 40
  -- }

  local fetched = client:get("/books/1/cover")
  print(fetched.status, fetched.fields:get("Content-Type"), #fetched:read_content())
  -- Prints: 200	image/png	40

  -- The client's claims are not the evidence: a text file called `cover.png`
  -- with the media type `image/png` is refused after its bytes are read.
  local fake = upload(1, {
    { name = "cover", filename = "cover.png", content_type = "image/png", content = "<?php echo 1;" },
  })
  print(fake.status, fake:read_json().detail)
  -- Prints: 415	The cover must be a PNG or a JPEG image.

  local empty = upload(1, { { name = "alt", content = "no image" } })
  print(empty.status, empty:read_json().detail)
  -- Prints: 422	The part `cover` is missing.

  -- A part over its limit is a 413, and the file is never kept.
  local large = upload(1, {
    { name = "cover", filename = "big.png", content = PNG .. ("x"):rep(600 * 1024) },
  })
  print(large.status, large:read_json().title)
  -- Prints: 413	Content Too Large
end)
