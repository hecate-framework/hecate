-- Prototype A: Data Mapper + Unit of Work + identity map (ADR 0011 as written).
local core = require "hecate.core"
local M = {}

-- Entities: plain classes, no knowledge of the database -------------------------------
---@class Author
local Author = core.class("Author")
function Author:init(name) self.name = name; self.books = {} end
core.finalise(Author)

---@class Book
local Book = core.class("Book")
function Book:init(title, pages, author) self.title = title; self.pages = pages; self.author = author end
core.finalise(Book)
M.Author, M.Book = Author, Book

-- Metadata, declared next to the entities but outside them ----------------------------
local metadata = {
  [Author] = { relation = "authors", key = "id", attrs = { "name" }, order = 1,
    has_many = { books = { entity = Book, foreign_key = "author_id", inverse = "author" } } },
  [Book] = { relation = "books", key = "id", attrs = { "title", "pages" }, order = 2,
    belongs_to = { author = { entity = Author, foreign_key = "author_id" } } },
}
M.metadata = metadata

-- Unit of work ------------------------------------------------------------------------
---@class UnitOfWork
local UnitOfWork = core.class("UnitOfWork")
function UnitOfWork:init(conn)
  self.conn = conn
  self.identity = {}       -- [Class][id] -> entity (identity map)
  self.snapshot = setmetatable({}, { __mode = "k" }) -- entity -> {attr=value} at load time
  self.new, self.removed = {}, {}
  self.ids = setmetatable({}, { __mode = "k" })      -- entity -> primary key
end
function UnitOfWork:persist(entity) self.new[#self.new + 1] = entity end
function UnitOfWork:remove(entity) self.removed[#self.removed + 1] = entity end

local function hydrate(uow, class, row)
  local md = metadata[class]
  local id = math.tointeger(tonumber(row[1]))
  local map = uow.identity[class]; if not map then map = {}; uow.identity[class] = map end
  local e = map[id]
  if e then return e end                      -- identity map: the same instance
  e = core.allocate(class)
  local snap = {}
  for i, a in ipairs(md.attrs) do
    local v = row[i + 1]
    if a == "pages" then v = math.tointeger(tonumber(v)) end
    e[a] = v; snap[a] = v
  end
  if class == Author then e.books = {} end
  map[id] = e; uow.ids[e] = id; uow.snapshot[e] = snap
  return e
end

local function columns(md) return "id, " .. table.concat(md.attrs, ", ") end

--- Repository-style finder; `with` loads has_many eagerly in ONE extra query.
function UnitOfWork:find_all(class, opts)
  opts = opts or {}
  local md = metadata[class]
  local rows = self.conn:query("SELECT " .. columns(md) .. " FROM " .. md.relation ..
    " ORDER BY id" .. (opts.limit and (" LIMIT " .. opts.limit) or ""), {})
  local out, by_id = {}, {}
  for i, row in ipairs(rows) do out[i] = hydrate(self, class, row); by_id[self.ids[out[i]]] = out[i] end
  for _, assoc in ipairs(opts.with or {}) do
    local rel = md.has_many[assoc]
    local cmd = metadata[rel.entity]
    local idlist = {}
    for id in pairs(by_id) do idlist[#idlist + 1] = id end
    if #idlist > 0 then
      local brows = self.conn:query("SELECT " .. columns(cmd) .. ", " .. rel.foreign_key .. " FROM " ..
        cmd.relation .. " WHERE " .. rel.foreign_key .. " IN (" .. table.concat(idlist, ",") .. ") ORDER BY id", {})
      for _, r in ipairs(brows) do
        local child = hydrate(self, rel.entity, r)
        local parent = by_id[math.tointeger(tonumber(r[#r]))]
        child.author = parent
        local seen = false
        for _, c in ipairs(parent[assoc]) do if c == child then seen = true end end
        if not seen then parent[assoc][#parent[assoc] + 1] = child end
      end
    end
  end
  return out
end

function UnitOfWork:find(class, id)
  local map = self.identity[class]
  if map and map[id] then return map[id] end  -- no query at all
  local md = metadata[class]
  local rows = self.conn:query("SELECT " .. columns(md) .. " FROM " .. md.relation .. " WHERE id = ?", { id })
  return rows[1] and hydrate(self, class, rows[1]) or nil
end

--- Computes the change set, orders it by dependency, runs it in one transaction.
function UnitOfWork:flush()
  local conn = self.conn
  conn:query("BEGIN", {})
  local ok, err = pcall(function()
    -- inserts: parents first (order), then children
    table.sort(self.new, function(a, b) return metadata[core.class_of(a)].order < metadata[core.class_of(b)].order end)
    for _, e in ipairs(self.new) do
      local class = core.class_of(e); local md = metadata[class]
      local cols, vals, ph = {}, {}, {}
      for _, a in ipairs(md.attrs) do cols[#cols + 1] = a; vals[#vals + 1] = e[a]; ph[#ph + 1] = "?" end
      for name, rel in pairs(md.belongs_to or {}) do
        cols[#cols + 1] = rel.foreign_key; vals[#vals + 1] = self.ids[e[name]]; ph[#ph + 1] = "?"
      end
      local r = conn:query("INSERT INTO " .. md.relation .. " (" .. table.concat(cols, ", ") ..
        ") VALUES (" .. table.concat(ph, ", ") .. ") RETURNING id", vals)
      local id = math.tointeger(tonumber(r[1][1]))
      self.ids[e] = id
      local map = self.identity[class]; if not map then map = {}; self.identity[class] = map end
      map[id] = e
      local snap = {}; for _, a in ipairs(md.attrs) do snap[a] = e[a] end
      self.snapshot[e] = snap
    end
    -- updates: only dirty attributes, found by comparing with the snapshot
    for class, map in pairs(self.identity) do
      local md = metadata[class]
      for id, e in pairs(map) do
        local snap = self.snapshot[e]
        local sets, vals = {}, {}
        for _, a in ipairs(md.attrs) do
          if e[a] ~= snap[a] then sets[#sets + 1] = a .. " = ?"; vals[#vals + 1] = e[a]; snap[a] = e[a] end
        end
        if #sets > 0 then
          vals[#vals + 1] = id
          conn:query("UPDATE " .. md.relation .. " SET " .. table.concat(sets, ", ") .. " WHERE id = ?", vals)
        end
      end
    end
    -- deletes: children first
    table.sort(self.removed, function(a, b) return metadata[core.class_of(a)].order > metadata[core.class_of(b)].order end)
    for _, e in ipairs(self.removed) do
      local class = core.class_of(e)
      conn:query("DELETE FROM " .. metadata[class].relation .. " WHERE id = ?", { self.ids[e] })
      self.identity[class][self.ids[e]] = nil
    end
  end)
  if not ok then conn:query("ROLLBACK", {}); error(err, 0) end
  conn:query("COMMIT", {})
  self.new, self.removed = {}, {}
end
core.finalise(UnitOfWork)
M.UnitOfWork = UnitOfWork
return M
