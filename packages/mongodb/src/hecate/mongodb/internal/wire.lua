-- OP_MSG framing (https://www.mongodb.com/docs/manual/reference/mongodb-wire-protocol/). The only opcode sent or
-- accepted; a request may add one section of kind 1 (documents) to its body, a reply is one section of kind 0.
global <const> require, error, string

local core = require("hecate.core")

local ProtocolError = core.ProtocolError

local OP_MSG = 2013
local HEADER_BYTES = 16
local CHECKSUM_PRESENT = 0x1
-- bits 0 to 15 are required: a receiver that does not know one must fail
local REQUIRED_BITS = 0xffff

---@class hecate.mongodb.internal.wire
local wire = {}

local function malformed(message) error(ProtocolError("mongodb: " .. message), 0) end

--- Frames `body`, an encoded document, as the request `request_id`, followed by a section of kind 1 when given.
--- Complexity: time O(n), space O(n)
--- n bytes of the body
---@param request_id integer
---@param body string
---@param sequence? string  the size, identifier and documents of a section of kind 1
---@return string message
function wire.request(request_id, body, sequence)
  local tail = sequence and "\1" .. sequence or ""
  return string.pack("<i4i4i4i4I4B", HEADER_BYTES + 5 + #body + #tail, request_id, 0, OP_MSG, 0, 0) .. body .. tail
end

--- Reads the reply to `request_id` and returns its body (*suspends*). A checksum is not verified.
--- Complexity: time O(n), space O(n)
--- n bytes of the reply
---@async
---@param reader hecate.net.BufferedReader
---@param request_id integer
---@param max_bytes integer  largest message accepted
---@return string body  the encoded document
function wire.read_reply(reader, request_id, max_bytes)
  local header = reader:read_exact(HEADER_BYTES)
  local length, _, response_to, opcode = string.unpack("<i4i4i4i4", header)
  if length < HEADER_BYTES + 5 or length > max_bytes then malformed("a message of invalid length") end
  if response_to ~= request_id then malformed("a reply to another request") end
  if opcode ~= OP_MSG then malformed("a reply that is not OP_MSG") end
  local payload = reader:read_exact(length - HEADER_BYTES, max_bytes)
  local flags, section = string.unpack("<I4B", payload)
  if flags & REQUIRED_BITS & ~CHECKSUM_PRESENT ~= 0 then malformed("a reply with flags that were not asked for") end
  if section ~= 0 then malformed("a reply without a body section first") end
  local last = #payload - (flags & CHECKSUM_PRESENT ~= 0 and 4 or 0)
  return payload:sub(6, last)
end

return wire
