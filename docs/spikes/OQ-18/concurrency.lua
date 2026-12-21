-- S7: two coroutines (tasks) and transparent suspension. Every statement is a suspension point.
package.path = "./?.lua;../../packages/core/src/?.lua;../../packages/core/src/?/init.lua;" .. package.path
local Pg = require "pg"; local dm = require "mapper"; local ar = require "active"
local function with_yield(conn)
  local raw = conn.query
  conn.query = function(self, sql, p) local r = raw(self, sql, p); coroutine.yield(); return r end
  return conn
end
local function run(tasks)
  local co = {}; for i, f in ipairs(tasks) do co[i] = coroutine.create(f) end
  local alive = true
  while alive do alive = false
    for _, c in ipairs(co) do if coroutine.status(c) ~= "dead" then alive = true
      local ok, e = coroutine.resume(c); if not ok then print("   task failed:", e) end end end
  end
end

print("== S7a active record, ONE ambient connection shared by two tasks")
local c = Pg.open(); c:reset_schema(); with_yield(c); ar.use(c)
run({
  function() pcall(ar.transaction, function() ar.Author({ name = "A" }):save(); ar.Author({ name = "A2" }):save() end) end,
  function() pcall(ar.transaction, function() ar.Author({ name = "B" }):save(); ar.Author({ name = "B" }):save() end) end, -- fails: duplicate
})
local rows = {}; for _, r in ipairs(Pg.query(c, "SELECT name FROM authors ORDER BY id", {})) do rows[#rows+1] = r[1] end
print("   rows:", table.concat(rows, ","), "(task A expected both A and A2 committed; task B none)")
c:close()

print("== S7b data mapper, one connection per unit of work (from a pool)")
local c1, c2 = Pg.open(), Pg.open(); c1:reset_schema(); with_yield(c1); with_yield(c2)
run({
  function() local u = dm.UnitOfWork(c1); u:persist(dm.Author("A")); u:persist(dm.Author("A2")); pcall(u.flush, u) end,
  function() local u = dm.UnitOfWork(c2); u:persist(dm.Author("B")); u:persist(dm.Author("B")); pcall(u.flush, u) end,
})
rows = {}; for _, r in ipairs(Pg.query(c1, "SELECT name FROM authors ORDER BY id", {})) do rows[#rows+1] = r[1] end
print("   rows:", table.concat(rows, ","))
c1:close(); c2:close()
