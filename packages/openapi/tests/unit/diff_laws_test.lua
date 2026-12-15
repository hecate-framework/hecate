---@diagnostic disable: need-check-nil, param-type-mismatch  -- the tests index tables they just asserted exist
-- Laws of `openapi.diff` on generated documents (seeded, the same sequence on every platform): the diff of a document with
-- itself is empty, the diff is the same for equal inputs, what one direction adds the other removes, and adding an
-- operation is never breaking while removing one always is (Phase 3 gate, test review).
local test = require("hecate.test")
local core = require("hecate.core")
local openapi = require("hecate.openapi")
local T = test.Case("OpenApiDiffLawsTest")

local function generator(seed)
  local state = seed
  return function(n)
    state = (state * 6364136223846793005 + 1442695040888963407) & 0x7fffffffffffffff
    return (state >> 33) % n
  end
end

local METHODS <const> = { "get", "post", "put", "delete", "patch" }
local SEGMENTS <const> = { "items", "users", "{id}", "orders", "v1", "health" }
local TYPES <const> = { "string", "integer", "boolean", "number" }

local function operation(rand)
  local properties, required = {}, {}
  for index = 1, 1 + rand(3) do
    local name = "p" .. index
    properties[name] = { type = TYPES[rand(#TYPES) + 1] }
    if rand(2) == 0 then required[#required + 1] = name end
  end
  local schema = { type = "object", properties = properties }
  if #required > 0 then schema.required = required end
  return { responses = { ["200"] = { description = "OK", content = { ["application/json"] = { schema = schema } } } } }
end

--- A random document: a few paths, a few methods each.
local function random_document(rand)
  local paths = {}
  for _ = 1, 1 + rand(4) do
    local path = "/" .. SEGMENTS[rand(#SEGMENTS) + 1] .. "/" .. SEGMENTS[rand(#SEGMENTS) + 1]
    paths[path] = paths[path] or {}
    for _ = 1, 1 + rand(3) do paths[path][METHODS[rand(#METHODS) + 1]] = operation(rand) end
  end
  return { openapi = "3.1.0", info = { title = "T", version = "1" }, paths = paths, components = { schemas = {} } }
end

local function copy(value)
  if type(value) ~= "table" then return value end
  local result = {}
  for key, item in pairs(value) do result[key] = copy(item) end
  return result
end

local function count(changes, kind)
  local n = 0
  for _, change in ipairs(changes) do if change.kind == kind then n = n + 1 end end
  return n
end

function T:test_a_document_has_no_change_with_itself_or_with_a_copy()
  for seed = 1, 60 do
    local document = random_document(generator(seed))
    self:assert_equal(0, #openapi.diff(document, document), ("seed %d"):format(seed))
    self:assert_equal(0, #openapi.diff(document, copy(document)), ("seed %d (copy)"):format(seed))
  end
end

function T:test_the_diff_is_deterministic()
  for seed = 1, 30 do
    local rand = generator(100 + seed)
    local old, new = random_document(rand), random_document(rand)
    local first, second = openapi.diff(old, new), openapi.diff(copy(old), copy(new))
    self:assert_equal(#first, #second, ("seed %d"):format(seed))
    for index, change in ipairs(first) do
      self:assert_equal(change.kind, second[index].kind, ("seed %d change %d"):format(seed, index))
      self:assert_equal(change.breaking, second[index].breaking, ("seed %d change %d"):format(seed, index))
    end
  end
end

function T:test_what_one_direction_adds_the_other_removes()
  local seen = 0
  for seed = 1, 60 do
    local rand = generator(500 + seed)
    local old, new = random_document(rand), random_document(rand)
    local forward, backward = openapi.diff(old, new), openapi.diff(new, old)
    self:assert_equal(count(forward, "operation_added"), count(backward, "operation_removed"), ("seed %d"):format(seed))
    self:assert_equal(count(forward, "operation_removed"), count(backward, "operation_added"), ("seed %d"):format(seed))
    self:assert_equal(count(forward, "path_added"), count(backward, "path_removed"), ("seed %d paths"):format(seed))
    seen = seen + count(forward, "operation_added") + count(forward, "operation_removed")
  end
  self:assert_true(seen > 20, "the generated pairs differ often enough to mean something")
end

function T:test_removing_an_operation_is_breaking_and_adding_one_is_not()
  for seed = 1, 60 do
    local rand = generator(900 + seed)
    local old = random_document(rand)
    local new = copy(old)
    local extra = "/extra" .. seed
    new.paths[extra] = { get = operation(rand) }
    for _, change in ipairs(openapi.diff(old, new)) do
      self:assert_true(change.breaking == false, ("seed %d: adding %s was reported as breaking"):format(seed, extra))
    end
    local removed = openapi.diff(new, old)
    local breaking = false
    for _, change in ipairs(removed) do if change.breaking then breaking = true end end
    self:assert_true(breaking, ("seed %d: removing %s was not reported as breaking"):format(seed, extra))
  end
end

return core.finalise(T)
