-- Tells whether a text is an internal IP address (OQ-206): the test a `check_address` policy needs against requests to
-- internal services. The blocks are those of the IANA IPv4 and IPv6 special-purpose address registries (RFC 6890).
global <const> require, type, error, ipairs, tonumber

local core = require("hecate.core")

-- { first address, prefix length }: not reachable, or not to be reached, across the public Internet.
local INTERNAL_V4 <const> = {
  { 0x00000000, 8 },  -- "this network" (RFC 791)
  { 0x0A000000, 8 },  -- private (RFC 1918)
  { 0x64400000, 10 }, -- shared address space (RFC 6598)
  { 0x7F000000, 8 },  -- loopback (RFC 1122)
  { 0xA9FE0000, 16 }, -- link local (RFC 3927), cloud metadata services included
  { 0xA83F8110, 32 }, -- the platform endpoint of Azure (168.63.129.16), internal although in no registry
  { 0xAC100000, 12 }, -- private (RFC 1918)
  { 0xC0000000, 24 }, -- IETF protocol assignments (RFC 6890)
  { 0xC0000200, 24 }, -- documentation (RFC 5737)
  { 0xC0586300, 24 }, -- former 6to4 relay anycast (RFC 7526)
  { 0xC0A80000, 16 }, -- private (RFC 1918)
  { 0xC6120000, 15 }, -- benchmarking (RFC 2544)
  { 0xC6336400, 24 }, -- documentation (RFC 5737)
  { 0xCB007100, 24 }, -- documentation (RFC 5737)
  { 0xE0000000, 3 },  -- multicast, reserved and limited broadcast (RFC 1112, RFC 919)
}

--- The 32 bits of a dotted-decimal address, or nil. A leading zero is refused: some readers take it as octal.
---@param text string
---@return integer?
local function ipv4(text)
  local a, b, c, d = text:match("^([0-9]+)%.([0-9]+)%.([0-9]+)%.([0-9]+)$")
  if not a then return nil end
  local value = 0
  for _, part in ipairs({ a, b, c, d }) do
    local number = tonumber(part, 10)
    if #part > 3 or (#part > 1 and part:sub(1, 1) == "0") or number > 255 then return nil end
    value = value << 8 | number
  end
  return value
end

--- Appends the 16-bit groups of one side of `::` to `groups`; false when the side is malformed.
---@param groups integer[]
---@param side string
---@param last boolean  whether the side ends the address, where a dotted-decimal tail is allowed
---@return boolean
local function append(groups, side, last)
  if side == "" then return true end
  local start = 1
  while true do
    local colon = side:find(":", start, true)
    local part = side:sub(start, colon and colon - 1 or nil)
    if #part <= 4 and part:find("^[0-9A-Fa-f]+$") then
      groups[#groups + 1] = tonumber(part, 16)
    else
      local tail = not colon and last and ipv4(part)
      if not tail then return false end
      groups[#groups + 1] = tail >> 16
      groups[#groups + 1] = tail & 0xFFFF
    end
    if not colon then return true end
    start = colon + 1
  end
end

--- The eight groups of an IPv6 address in the text forms of RFC 4291, section 2.2, or nil. A zone identifier is not
--- read: only scoped addresses carry one.
---@param text string
---@return integer[]?
local function ipv6(text)
  if #text > 45 then return nil end
  local head, tail = text:match("^(.-)::(.*)$")
  local groups = {}
  if not head then
    if not append(groups, text, true) or #groups ~= 8 then return nil end
    return groups
  end
  if tail:find("::", 1, true) or not append(groups, head, false) then return nil end
  local rest = {}
  if not append(rest, tail, true) or #groups + #rest > 7 then return nil end
  for _ = 1, 8 - #groups - #rest do groups[#groups + 1] = 0 end
  for _, group in ipairs(rest) do groups[#groups + 1] = group end
  return groups
end

---@param value integer  32 bits
---@return boolean
local function is_internal_v4(value)
  for _, block in ipairs(INTERNAL_V4) do
    local shift = 32 - block[2]
    if value >> shift == block[1] >> shift then return true end
  end
  return false
end

--- Only global unicast (`2000::/3`) is public, less the special blocks inside it.
---@param g integer[]
---@return boolean
local function is_internal_v6(g)
  -- NAT64 (RFC 6052): the translator reaches the IPv4 address of the last 32 bits.
  if g[1] == 0x64 and g[2] == 0xFF9B and g[3] == 0 and g[4] == 0 and g[5] == 0 and g[6] == 0 then
    return is_internal_v4(g[7] << 16 | g[8])
  end
  if g[1] >> 13 ~= 1 then return true end
  if g[1] == 0x2001 then return g[2] < 0x200 or g[2] == 0x0DB8 end -- protocol assignments (Teredo), documentation
  if g[1] == 0x2002 then return is_internal_v4(g[2] << 16 | g[3]) end -- 6to4 (RFC 3056)
  return g[1] == 0x3FFF and g[2] < 0x1000 -- documentation (RFC 9637)
end

--- The address helper of `hecate.net`.
---@class hecate.net.address
local address = {}

--- Tells whether an IP address is internal: loopback, private, link local, multicast or any other special-purpose block
--- that is not a public destination. A text that is not an IP address is internal too, so that a policy built on this
--- test fails closed. Use it in the `check_address` option of `net.connect`, `net.connect_tls` and `http.Client`:
--- `check_address = function(ip) return not net.is_internal_address(ip) end`.
---
--- Raises `hecate.core.ArgumentError` when `ip` is not a string.
---
--- Complexity: time O(n), space O(1)
--- n length of the text
---@param ip string
---@return boolean internal
function address.is_internal_address(ip)
  if type(ip) ~= "string" then
    error(core.ArgumentError("net.is_internal_address: expected an IP address as a string, got " .. type(ip)), 2)
  end
  local v4 = ipv4(ip)
  if v4 then return is_internal_v4(v4) end
  local v6 = ipv6(ip)
  if v6 then return is_internal_v6(v6) end
  return true
end

return address
