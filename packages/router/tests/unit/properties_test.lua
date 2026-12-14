---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields  -- the tests build tables the annotations do not describe
-- Deterministic property tests (seeded generators, the same sequence on every platform): generated route tables are
-- matched against a brute-force oracle, and the cost of matching a static path is shown not to depend on the table.
local test = require("hecate.test")
local router = require("hecate.router")
local T = test.Case("RouterPropertiesTest")

local function generator(seed)
  local state = seed
  return function(n)
    state = (state * 6364136223846793005 + 1442695040888963407) & 0x7fffffffffffffff
    return (state >> 33) % n
  end
end

local LITERALS <const> = { "a", "b", "c", "users", "x1" }
local METHODS <const> = { "GET", "POST", "PUT", "DELETE" }

--- A random template as a list of kinds, and its text; parameter names are unique per template.
local function random_template(rand)
  local kinds, parts = {}, {}
  local count = 1 + rand(4)
  for i = 1, count do
    local roll = rand(10)
    if roll < 5 then
      kinds[i] = LITERALS[rand(#LITERALS) + 1]
      parts[i] = kinds[i]
    elseif roll < 9 or i < count then
      kinds[i] = "{}"
      parts[i] = "{p" .. i .. "}"
    else
      kinds[i] = "{...}"
      parts[i] = "{p" .. i .. "...}"
    end
  end
  return kinds, "/" .. table.concat(parts, "/")
end

--- Rank of a segment kind in the precedence order: static, parameter, wildcard.
local function rank(kind) return kind == "{...}" and 3 or kind == "{}" and 2 or 1 end

--- Whether a template (kinds) matches the segments of a request path.
local function template_matches(kinds, segments)
  for i, kind in ipairs(kinds) do
    if kind == "{...}" then return #segments >= i end
    if segments[i] == nil then return false end
    if kind ~= "{}" and kind ~= segments[i] then return false end
  end
  return #kinds == #segments
end

--- True when template `a` has precedence over `b`: the first difference decides, static before parameter before wildcard.
local function precedes(a, b)
  for i = 1, math.max(#a, #b) do
    if a[i] ~= b[i] then
      if a[i] == nil then return true end
      if b[i] == nil then return false end
      local ra, rb = rank(a[i]), rank(b[i])
      if ra ~= rb then return ra < rb end
      return a[i] < b[i]
    end
  end
  return false
end

local function random_path(rand)
  local segments = {}
  for i = 1, 1 + rand(5) do segments[i] = LITERALS[rand(#LITERALS) + 1] end
  return segments
end

function T:test_the_router_agrees_with_a_brute_force_oracle_on_generated_tables()
  for seed = 1, 60 do
    local rand = generator(seed)
    local list, entries, taken = {}, {}, {}
    for _ = 1, 3 + rand(12) do
      local kinds, text = random_template(rand)
      local method = METHODS[rand(#METHODS) + 1]
      local shape = method .. " " .. table.concat(kinds, "/")
      if not taken[shape] then
        taken[shape] = true
        local route = { method = method, path = text, name = "r" .. (#list + 1) }
        list[#list + 1] = route
        entries[#entries + 1] = { route = route, kinds = kinds }
      end
    end
    local r = router.Router(list, { automatic_head = false, automatic_options = false })
    for _ = 1, 40 do
      local segments = random_path(rand)
      local method = METHODS[rand(#METHODS) + 1]
      local best, any = nil, false
      for _, entry in ipairs(entries) do
        if template_matches(entry.kinds, segments) then
          any = true
          if entry.route.method == method and (best == nil or precedes(entry.kinds, best.kinds)) then best = entry end
        end
      end
      local m = r:match(method, "/" .. table.concat(segments, "/"))
      local label = ("seed %d %s /%s"):format(seed, method, table.concat(segments, "/"))
      if best then
        self:assert_equal(200, m.status, label)
        self:assert_true(m.route == best.route, label .. ": expected " .. best.route.path .. ", got " .. tostring(m.route and m.route.path))
      elseif any then
        self:assert_equal(405, m.status, label)
      else
        self:assert_equal(404, m.status, label)
      end
    end
  end
end

function T:test_every_declared_route_is_found_by_its_own_reverse_url()
  for seed = 1, 30 do
    local rand = generator(1000 + seed)
    local list, taken = {}, {}
    for _ = 1, 5 + rand(15) do
      local kinds, text = random_template(rand)
      local shape = table.concat(kinds, "/")
      if not taken[shape] then
        taken[shape] = true
        list[#list + 1] = { method = "GET", path = text, name = "r" .. (#list + 1) }
      end
    end
    local r = router.Router(list)
    for _, route in ipairs(list) do
      local parameters = {}
      for name, wildcard in route.path:gmatch("{([%w]+)(%.?%.?%.?)}") do
        parameters[name] = wildcard == "" and ("v " .. name) or "w/" .. name
      end
      local url = r:url_for(route.name, parameters)
      local m = r:match("GET", url)
      self:assert_equal(200, m.status, url)
      -- A more specific route may take precedence over this one; the parameters it binds then differ.
      if m.route == route then
        for name, value in pairs(parameters) do self:assert_equal(value, m.parameters[name], url) end
      end
    end
  end
end

--- The number of VM instructions executed by `fn`.
local function instructions(fn)
  local count = 0
  debug.sethook(function() count = count + 1 end, "", 1)
  local ok, err = pcall(fn)
  debug.sethook()
  if not ok then error(err, 0) end
  return count
end

function T:test_the_cost_of_matching_a_static_path_does_not_depend_on_the_number_of_routes()
  local function table_of(size)
    local list = {}
    for i = 1, size do
      list[#list + 1] = { method = "GET", path = ("/api/v1/resource%d/{id}/items/%d"):format(i, i) }
      list[#list + 1] = { method = "GET", path = ("/static%d/{rest...}"):format(i) }
    end
    list[#list + 1] = { method = "GET", path = "/api/v1/target/{id}/items/last", name = "target" }
    return router.Router(list)
  end
  local small, large = table_of(5), table_of(5000)
  local function cost(r) return instructions(function() r:match("GET", "/api/v1/target/42/items/last") end) end
  cost(small); cost(large) -- warm up
  self:assert_equal(cost(small), cost(large), "the same instructions for 11 and 10001 routes")
  local function miss(r) return instructions(function() r:match("GET", "/api/v1/nothing/42/items/last") end) end
  self:assert_equal(miss(small), miss(large))
end

function T:test_the_cost_does_not_depend_on_the_siblings_of_the_matched_node()
  local function table_of(size)
    local list = { { method = "GET", path = "/api/v1/target/{id}" } }
    for i = 1, size do list[#list + 1] = { method = "GET", path = ("/api/v1/res%d/{id}"):format(i) } end
    return router.Router(list)
  end
  local small, large = table_of(5), table_of(5000)
  local function hit(r) return instructions(function() r:match("GET", "/api/v1/target/42") end) end
  local function wrong_method(r) return instructions(function() r:match("POST", "/api/v1/target/42") end) end
  hit(small); hit(large)
  self:assert_equal(hit(small), hit(large), "a hit under a wide fan-out")
  self:assert_equal(wrong_method(small), wrong_method(large), "a 405 under a wide fan-out")
end

function T:test_the_cost_grows_with_the_path_length()
  local r = router.Router({ { method = "GET", path = "/{rest...}" } })
  local function cost(path) return instructions(function() r:match("GET", path) end) end
  cost("/a")
  self:assert_true(cost("/a/b/c/d/e/f/g/h") > cost("/a/b"))
end


-- OQ-84 (owner decision, 2026-12-13): wider properties.

local path_module = require("hecate.router.path")

--- Random bytes, including the ones the path rules care about.
local function random_text(rand, with_nul)
  local alphabet = { "a", "Z", "0", " ", "%", "/", ".", "\\", ":", "\195\169", "\255", "-", "~", "?", "#", "{", "}" }
  if with_nul then alphabet[#alphabet + 1] = "\0" end
  local out = {}
  for i = 1, 1 + rand(8) do out[i] = alphabet[rand(#alphabet) + 1] end
  return table.concat(out)
end

function T:test_decode_inverts_encode_and_an_encoded_text_holds_no_delimiter()
  for seed = 1, 300 do
    local text = random_text(generator(seed))
    local encoded = path_module.encode(text)
    self:assert_equal(text, path_module.decode(encoded), ("seed %d"):format(seed))
    self:assert_nil(encoded:find("[/?#\\ ]"), ("seed %d: %q has a delimiter left"):format(seed, encoded))
  end
end

function T:test_a_text_with_a_nul_byte_is_never_decoded()
  for seed = 1, 100 do
    local text = random_text(generator(3000 + seed), true) .. "\0"
    local decoded, reason = path_module._decode(path_module.encode(text))
    self:assert_nil(decoded, ("seed %d"):format(seed))
    self:assert_equal("encoded_nul", reason)
  end
end

function T:test_split_returns_the_encoded_segments_whatever_they_hold()
  for seed = 1, 200 do
    local rand = generator(5000 + seed)
    local segments, encoded = {}, {}
    for i = 1, 1 + rand(5) do
      local text = random_text(rand)
      if text ~= "." and text ~= ".." then
        segments[#segments + 1] = text
        encoded[#encoded + 1] = path_module.encode(text)
      end
    end
    if #segments > 0 then
      local got = path_module.split("/" .. table.concat(encoded, "/"), "strict")
      self:assert_equal(#segments, #got, ("seed %d"):format(seed))
      for i, text in ipairs(segments) do self:assert_equal(text, got[i], ("seed %d segment %d"):format(seed, i)) end
    end
  end
end

function T:test_dot_segments_never_leave_the_root_and_never_survive()
  for seed = 1, 200 do
    local rand = generator(9000 + seed)
    local parts = {}
    for i = 1, 1 + rand(8) do
      local roll = rand(4)
      parts[i] = roll == 0 and ".." or roll == 1 and "." or LITERALS[rand(#LITERALS) + 1]
    end
    local got = path_module.split("/" .. table.concat(parts, "/"), "strict")
    if got ~= nil then
      for _, segment in ipairs(got) do
        self:assert_true(segment ~= "." and segment ~= "..", ("seed %d left a dot segment"):format(seed))
      end
    end
  end
end

function T:test_templates_with_the_same_shape_and_method_are_ambiguous_whatever_the_parameter_names()
  for seed = 1, 80 do
    local rand = generator(20000 + seed)
    local kinds, text = random_template(rand)
    local other = text:gsub("{p(%d+)", "{q%1")
    local method = METHODS[rand(#METHODS) + 1]
    local err = self:assert_error(function()
      router.Router({ { method = method, path = text }, { method = method, path = other } })
    end)
    self:assert_equal("ambiguous_route", err.context.reason, text .. " vs " .. other)
    self:assert_equal(1, err.context.other_index)
    -- the same pair under two methods is a valid table
    local ok = router.Router({ { method = "GET", path = text }, { method = "POST", path = other } })
    self:assert_not_nil(ok, #kinds .. " segments")
  end
end

function T:test_a_deep_table_does_not_make_a_failing_match_cost_more_than_linear_in_the_depth()
  -- Adversarial: at each level a parameter and a literal sibling both exist, and the request fails at the very end, so
  -- a backtracking matcher would try every combination (2^depth).
  local function table_of(depth)
    local list, left, right = {}, {}, {}
    for level = 1, depth do left[level] = "{p" .. level .. "}"; right[level] = "{p" .. level .. "}" end
    left[depth + 1] = "left"
    right[depth + 1] = "right"
    list[1] = { method = "GET", path = "/" .. table.concat(left, "/") }
    list[2] = { method = "GET", path = "/" .. table.concat(right, "/") }
    for level = 1, depth do
      local parts = {}
      for k = 1, level - 1 do parts[k] = "{p" .. k .. "}" end
      parts[level] = "a"
      parts[level + 1] = "{r}"
      list[#list + 1] = { method = "GET", path = "/" .. table.concat(parts, "/") .. "/z" .. level }
    end
    return router.Router(list)
  end
  local function cost(depth)
    local r = table_of(depth)
    local request = "/" .. string.rep("a/", depth) .. "nothing"
    r:match("GET", request)
    return instructions(function() r:match("GET", request) end)
  end
  local c8, c16, c32 = cost(8), cost(16), cost(32)
  self:assert_true(c16 < c8 * 6, ("depth 8 -> 16: %d -> %d instructions"):format(c8, c16))
  self:assert_true(c32 < c16 * 6, ("depth 16 -> 32: %d -> %d instructions"):format(c16, c32))
end

function T:test_the_cost_of_a_wildcard_match_is_proportional_to_the_path_length()
  local r = router.Router({ { method = "GET", path = "/files/{rest...}" } })
  local function cost(segments)
    local request = "/files/" .. string.rep("s/", segments - 1) .. "s"
    r:match("GET", request)
    return instructions(function() r:match("GET", request) end)
  end
  local c16, c64, c256 = cost(16), cost(64), cost(256)
  -- 4 times the length costs between 2 and 8 times the instructions (linear: about 4)
  self:assert_true(c64 > c16 * 2 and c64 < c16 * 8, ("16 -> 64 segments: %d -> %d"):format(c16, c64))
  self:assert_true(c256 > c64 * 2 and c256 < c64 * 8, ("64 -> 256 segments: %d -> %d"):format(c64, c256))
end


function T:test_a_static_segment_costs_the_same_whatever_the_affixed_siblings_of_its_node()
  -- R-2 of the Phase 2 gate review: a static child is one hash lookup, and the affixed siblings of a node (which are
  -- scanned one by one) are not looked at when the static branch serves the request.
  local function table_of(size)
    local list = { { method = "GET", path = "/f/target/items" } }
    for i = 1, size do list[#list + 1] = { method = "GET", path = ("/f/{x}.e%d/items"):format(i) } end
    for i = 1, size do list[#list + 1] = { method = "GET", path = ("/f/static%d/items"):format(i) } end
    return router.Router(list)
  end
  local small, large = table_of(5), table_of(500)
  local function hit(r) return instructions(function() r:match("GET", "/f/target/items") end) end
  hit(small); hit(large)
  self:assert_equal(hit(small), hit(large), "a static hit beside 5 and 500 affixed siblings")
end

return require("hecate.core").finalise(T)
