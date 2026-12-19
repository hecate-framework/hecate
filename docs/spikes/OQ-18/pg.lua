-- Throwaway PostgreSQL connection for the OQ-18 spike: one psql process per connection,
-- driven through a FIFO. The real driver is the `postgresql` package (not written yet).
-- Parameters are quoted client-side here only because the spike has no wire driver.
local Pg = {}
Pg.__index = Pg
local SEP, END = "\31", "<<END>>"

local function quote(v)
  if v == nil then return "NULL" end
  local t = type(v)
  if t == "number" then return (math.type(v) == "integer") and string.format("%d", v) or string.format("%.17g", v) end
  if t == "boolean" then return v and "TRUE" or "FALSE" end
  return "'" .. tostring(v):gsub("'", "''") .. "'"
end

function Pg.open(counter)
  local self = setmetatable({ queries = 0, log = {} }, Pg)
  self.fifo = os.tmpname(); os.remove(self.fifo)
  assert(os.execute("mkfifo " .. self.fifo))
  self.out = assert(io.popen(string.format(
    "PGPASSWORD=spike psql -X -q -A -t -F '%s' -h 127.0.0.1 -U spike oq18 < %s 2>&1", SEP, self.fifo), "r"))
  self.inp = assert(io.open(self.fifo, "w")); self.inp:setvbuf("no")
  return self
end

--- Runs SQL with `?` placeholders; returns rows as arrays of strings (nil for NULL is not distinguished).
function Pg:query(sql, params)
  local i = 0
  sql = sql:gsub("%?", function() i = i + 1; return quote(params[i]) end)
  self.queries = self.queries + 1
  self.log[#self.log + 1] = sql
  self.inp:write(sql, ";\n\\echo ", END, "\n")
  local rows, err = {}, nil
  for line in self.out:lines() do
    if line == END then break end
    if line:match("^ERROR:") then err = line
    elseif not err then
      local row = {}
      for f in (line .. SEP):gmatch("(.-)" .. SEP) do row[#row + 1] = f end
      rows[#rows + 1] = row
    end
  end
  if err then error(err, 2) end
  return rows
end

function Pg:close()
  self.inp:close(); self.out:close(); os.remove(self.fifo)
end

function Pg:reset_schema()
  self:query("DROP TABLE IF EXISTS books, authors CASCADE", {})
  self:query("CREATE TABLE authors (id serial PRIMARY KEY, name text NOT NULL UNIQUE)", {})
  self:query("CREATE TABLE books (id serial PRIMARY KEY, title text NOT NULL, " ..
    "pages integer NOT NULL, author_id integer NOT NULL REFERENCES authors(id))", {})
end

return Pg
