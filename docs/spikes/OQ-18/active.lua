-- Prototype B: Active Record. Entities persist themselves; a base class holds the behaviour.
local core = require "hecate.core"
local M = {}
local conn  -- the ambient connection (in Hecate it would be the reactor ambient context)
function M.use(c) conn = c end

---@class Model
local Model = core.class("Model")
function Model:init(attrs)
  self._persisted, self._dirty = false, {}
  for k, v in pairs(attrs or {}) do self[k] = v end
end
local function track(class, attrs)
  -- dirty tracking through __newindex would cost a proxy per instance; the prototype marks on set()
  return attrs
end

function Model.hydrate(class, row, extra)
  local e = core.allocate(class)
  e._persisted, e._dirty = true, {}
  e.id = math.tointeger(tonumber(row[1]))
  for i, a in ipairs(class.attrs) do
    local v = row[i + 1]; if a == "pages" then v = math.tointeger(tonumber(v)) end
    e[a] = v
  end
  if extra then e.author_id = math.tointeger(tonumber(extra)) end
  return e
end

local function cols(class) return "id, " .. table.concat(class.attrs, ", ") .. (class.fk and (", " .. class.fk) or "") end

function Model.all(class, limit)
  local rows = conn:query("SELECT " .. cols(class) .. " FROM " .. class.relation .. " ORDER BY id" ..
    (limit and (" LIMIT " .. limit) or ""), {})
  local out = {}
  for i, r in ipairs(rows) do out[i] = Model.hydrate(class, r, class.fk and r[#r]) end
  return out
end

function Model.find(class, id)
  local rows = conn:query("SELECT " .. cols(class) .. " FROM " .. class.relation .. " WHERE id = ?", { id })
  return rows[1] and Model.hydrate(class, rows[1], class.fk and rows[1][#rows[1]]) or nil
end

function Model:set(k, v) if self[k] ~= v then self[k] = v; self._dirty[k] = true end end

function Model:save()
  local class = core.class_of(self)
  if not self._persisted then
    local c, v, ph = {}, {}, {}
    for _, a in ipairs(class.attrs) do c[#c + 1] = a; v[#v + 1] = self[a]; ph[#ph + 1] = "?" end
    if class.fk then c[#c + 1] = class.fk; v[#v + 1] = self.author_id; ph[#ph + 1] = "?" end
    local r = conn:query("INSERT INTO " .. class.relation .. " (" .. table.concat(c, ", ") ..
      ") VALUES (" .. table.concat(ph, ", ") .. ") RETURNING id", v)
    self.id = math.tointeger(tonumber(r[1][1])); self._persisted = true
  else
    local sets, v = {}, {}
    for k in pairs(self._dirty) do sets[#sets + 1] = k .. " = ?"; v[#v + 1] = self[k] end
    if #sets > 0 then
      v[#v + 1] = self.id
      conn:query("UPDATE " .. class.relation .. " SET " .. table.concat(sets, ", ") .. " WHERE id = ?", v)
    end
    self._dirty = {}
  end
  return self
end

function Model:delete() conn:query("DELETE FROM " .. core.class_of(self).relation .. " WHERE id = ?", { self.id }) end

--- Explicit transaction: the developer wraps the saves; there is no flush ordering.
function M.transaction(fn)
  conn:query("BEGIN", {})
  local ok, err = pcall(fn)
  if not ok then conn:query("ROLLBACK", {}); error(err, 0) end
  conn:query("COMMIT", {})
end

core.finalise(Model)

---@class Author : Model
local Author = core.class("Author", Model)
Author.relation, Author.attrs = "authors", { "name" }
function Author:books()                 -- lazy: one query per call, no identity map, no cache
  local rows = conn:query("SELECT " .. cols(M.Book) .. " FROM books WHERE author_id = ? ORDER BY id", { self.id })
  local out = {}
  for i, r in ipairs(rows) do out[i] = Model.hydrate(M.Book, r, r[#r]) end
  return out
end
function Author.all_with_books(limit)   -- eager variant, hand-written: one extra query
  local authors = Model.all(Author, limit)
  local by_id, ids = {}, {}
  for _, a in ipairs(authors) do by_id[a.id] = a; a._books = {}; ids[#ids + 1] = a.id end
  if #ids > 0 then
    for _, r in ipairs(conn:query("SELECT " .. cols(M.Book) .. " FROM books WHERE author_id IN (" ..
        table.concat(ids, ",") .. ") ORDER BY id", {})) do
      local b = Model.hydrate(M.Book, r, r[#r]); local a = by_id[b.author_id]
      a._books[#a._books + 1] = b
    end
  end
  return authors
end
core.finalise(Author)

---@class Book : Model
local Book = core.class("Book", Model)
Book.relation, Book.attrs, Book.fk = "books", { "title", "pages" }, "author_id"
function Book:author() return Model.find(Author, self.author_id) end
core.finalise(Book)
M.Author, M.Book, M.Model = Author, Book, Model
return M
