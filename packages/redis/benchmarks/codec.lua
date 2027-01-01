-- Micro-benchmark: the RESP codec of `redis` (no server): the encoding of commands and the decoding of replies
-- from an in-memory stream, the work the client does around each round trip.
-- Usage: lua packages/redis/benchmarks/codec.lua   (from the repository root)
global <const> _VERSION, package, string, print, require, ipairs, os
for _, name in ipairs({ "core", "reactor", "net", "redis" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end
local version = _VERSION:match("%d+%.%d+")
for _, tree in ipairs({ ".hecate/rocks", "spikes/rocks" }) do
  package.cpath = tree .. "/lib/lua/" .. version .. "/?.so;" .. package.cpath
end
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local resp = require("hecate.redis.resp")

local COUNT = 50000

local function measure(label, count, unit, body)
  local start = os.clock()
  body()
  print(string.format("%s %.0f %s", label, count / (os.clock() - start), unit))
end

-- A reader that receives `wire` in chunks of 16 KiB.
local function reader_of(wire)
  local position = 1
  return net.BufferedReader({
    read = function()
      if position > #wire then return nil end
      local chunk = wire:sub(position, position + 16383)
      position = position + 16384
      return chunk
    end,
    write = function() end,
    close = function() end,
    is_closed = function() return false end,
  })
end

reactor.run(function()
  local value = string.rep("x", 100)
  measure("encode a SET", COUNT, "commands/s", function()
    for i = 1, COUNT do resp.encode({ "SET", "key:" .. i, value }) end
  end)
  local bulk = reader_of(string.rep("$100\r\n" .. value .. "\r\n", COUNT))
  measure("decode a bulk string", COUNT, "replies/s", function()
    for _ = 1, COUNT do resp.decode(bulk) end
  end)
  local map = "%10\r\n" .. string.rep("$5\r\nfield\r\n:123456\r\n", 10)
  local maps = reader_of(string.rep(map, COUNT // 10))
  measure("decode a map of 10 entries", COUNT // 10, "replies/s", function()
    for _ = 1, COUNT // 10 do resp.decode(maps) end
  end)
end)
