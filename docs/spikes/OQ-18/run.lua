package.path = "./?.lua;../../packages/core/src/?.lua;../../packages/core/src/?/init.lua;" .. package.path
local Pg = require "pg"
local dm = require "mapper"
local ar = require "active"
local conn = Pg.open()
ar.use(conn)

local function seed(n)
  conn:reset_schema()
  conn:query("INSERT INTO authors(name) SELECT 'author ' || g FROM generate_series(1, ?) g", { n })
  conn:query("INSERT INTO books(title, pages, author_id) SELECT 'book ' || g || '-' || a, 100 + g, a " ..
    "FROM generate_series(1, 4) g, generate_series(1, ?) a", { n })
end

local function measure(name, fn)
  collectgarbage(); collectgarbage("stop")
  local q0, m0, t0 = conn.queries, collectgarbage("count"), os.clock()
  local r = fn()
  local t1, m1, q1 = os.clock(), collectgarbage("count"), conn.queries
  collectgarbage("restart")
  print(string.format("%-46s queries=%3d  alloc=%7.1f KiB  cpu=%6.2f ms", name, q1 - q0, m1 - m0, (t1 - t0) * 1000))
  return r
end

print("== S1 create one author with 3 books, one transaction")
conn:reset_schema()
measure("data mapper", function()
  local uow = dm.UnitOfWork(conn)
  local a = dm.Author("Ursula"); for i = 1, 3 do local b = dm.Book("t" .. i, 100 * i, a); a.books[#a.books + 1] = b; uow:persist(b) end
  uow:persist(a); uow:flush()
end)
conn:reset_schema()
measure("active record", function()
  ar.transaction(function()
    local a = ar.Author({ name = "Ursula" }):save()
    for i = 1, 3 do ar.Book({ title = "t" .. i, pages = 100 * i, author_id = a.id }):save() end
  end)
end)
print("   inserted books:", conn:query("SELECT count(*) FROM books", {})[1][1])

print("== S2 list 50 authors with their book titles")
seed(50)
measure("data mapper, eager (with books)", function()
  local uow = dm.UnitOfWork(conn); local n = 0
  for _, a in ipairs(uow:find_all(dm.Author, { with = { "books" } })) do n = n + #a.books end; return n
end)
measure("active record, eager (hand-written)", function()
  local n = 0; for _, a in ipairs(ar.Author.all_with_books()) do n = n + #a._books end; return n
end)
measure("active record, lazy a:books() (N+1)", function()
  local n = 0; for _, a in ipairs(ar.Model.all(ar.Author)) do n = n + #a:books() end; return n
end)

print("== S3 load 50 authors + books, change pages of 100 books, flush")
seed(50)
measure("data mapper (change tracking, no explicit save)", function()
  local uow = dm.UnitOfWork(conn)
  local authors = uow:find_all(dm.Author, { with = { "books" } })
  local n = 0
  for _, a in ipairs(authors) do for i, b in ipairs(a.books) do if i <= 2 then b.pages = b.pages + 1; n = n + 1 end end end
  uow:flush()
  local before = conn.queries; uow:flush()
  print("   second flush (nothing changed) issued", conn.queries - before - 2, "statements besides BEGIN/COMMIT")
end)
seed(50)
measure("active record (set + save each)", function()
  ar.transaction(function()
    for _, a in ipairs(ar.Author.all_with_books()) do
      for i, b in ipairs(a._books) do if i <= 2 then b:set("pages", b.pages + 1); b:save() end end
    end
  end)
end)

print("== S4 failure inside the transaction (duplicate author name)")
seed(1)
local ok, err = pcall(function()
  local uow = dm.UnitOfWork(conn)
  uow:persist(dm.Author("new one")); uow:persist(dm.Author("author 1")); uow:flush()
end)
print("   data mapper:   ok=" .. tostring(ok), "rows after:", conn:query("SELECT count(*) FROM authors", {})[1][1])
ok = pcall(function() ar.transaction(function()
  ar.Author({ name = "new one" }):save(); ar.Author({ name = "author 1" }):save() end) end)
print("   active record: ok=" .. tostring(ok), "rows after:", conn:query("SELECT count(*) FROM authors", {})[1][1])

print("== S5 identity: find the same author twice")
seed(3)
local uow = dm.UnitOfWork(conn)
local q = conn.queries
local a1, a2 = uow:find(dm.Author, 2), uow:find(dm.Author, 2)
print("   data mapper:   same instance=" .. tostring(a1 == a2), "queries=" .. (conn.queries - q))
q = conn.queries
local b1, b2 = ar.Model.find(ar.Author, 2), ar.Model.find(ar.Author, 2)
print("   active record: same instance=" .. tostring(b1 == b2), "queries=" .. (conn.queries - q))

print("== S6 domain object without a database")
local a = dm.Author("pure"); print("   data mapper: constructed and used, no connection needed:", a.name)
print("   active record: construct needs no connection either; save/find need the ambient one:",
  pcall(function() ar.use(nil); return ar.Author({ name = "x" }):save() end))
conn:close()
