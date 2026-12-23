-- The hot paths of the driver that need no server: the decoding of text rows and of binary rows, the encoding of
-- `COM_STMT_EXECUTE`, the framing of packets, and the `caching_sha2_password` scramble (three SHA-256 hashes of luasodium, run once
-- per login; reported only when luasodium is installed).
-- ADR 0014: if the protocol code proves to be a bottleneck against the reference clients, the hot paths named there are the candidates
-- for a native accelerator. The end-to-end scenarios (`db-single`, `db-multiple`, `db-updates`) need the ORM and are not written yet.
-- Usage: lua packages/mysql/benchmarks/protocol.lua   (from the repository root)
global <const> package, os, string, print, require, table, ipairs
for _, name in ipairs({ "core", "reactor", "net", "sql", "query", "mysql" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end

local sql = require("hecate.sql")
local packet = require("hecate.mysql.packet")
local messages = require("hecate.mysql.messages")
local text = require("hecate.mysql.text")
local binary = require("hecate.mysql.binary")
local auth = require("hecate.mysql.auth")
local crypto = require("hecate.mysql.crypto")

local ROUNDS, SECONDS = 5, 0.25

local function rate(step)
  local samples = {}
  step()
  for i = 1, ROUNDS do
    local count, start = 0, os.clock()
    repeat
      for _ = 1, 100 do step() end
      count = count + 100
    until os.clock() - start >= SECONDS
    samples[i] = count / (os.clock() - start)
  end
  table.sort(samples)
  return samples[(ROUNDS + 1) // 2]
end

local function report(name, value, unit) print(string.format("%-40s %12.0f %s", name, value, unit)) end

-- Six columns: int, varchar, double, date, decimal, datetime.
local TYPES = { 3, 253, 5, 10, 246, 12 }
local definitions = {}
for i, code in ipairs(TYPES) do definitions[i] = { name = "c" .. i, type = code, flags = 0 } end

local values = { "42", "hello world", "2.5", "2024-02-29", "12.50", "2024-02-29 13:45:10" }
local parts = {}
for i, value in ipairs(values) do parts[i] = packet.lenenc_string(value) end
local text_row = table.concat(parts)

report("parse a text row (6 values)", rate(function() messages.parse_text_row(text_row, 6) end), "rows/s")

local texts = messages.parse_text_row(text_row, 6)
report("decode the values of a text row by type", rate(function()
  for i = 1, 6 do text.decode_value(texts[i], TYPES[i]) end
end), "rows/s")

local binary_row = table.concat({
  "\0", "\0", string.pack("<i4", 42), packet.lenenc_string("hello world"), string.pack("<d", 2.5),
  string.pack("<BI2BB", 4, 2024, 2, 29), packet.lenenc_string("12.50"),
  string.pack("<BI2BBBBB", 7, 2024, 2, 29, 13, 45, 10),
})
report("decode a binary row (6 values)", rate(function() binary.parse_row(binary_row, definitions) end), "rows/s")

local params = { 42, "hello world", 2.5, true, sql.NULL, sql.Date(2024, 2, 29) }
report("encode COM_STMT_EXECUTE (6 parameters)", rate(function() binary.execute(1, params) end), "ops/s")

local small, large = string.rep("x", 64), string.rep("x", 16 * 1024)
report("frame a packet (64 bytes)", rate(function() packet.frame(small, 0) end), "ops/s")
report("frame a packet (16 KiB)", rate(function() packet.frame(large, 0) end), "ops/s")

if crypto.available() then
  local nonce = string.rep("n", 20)
  local started, runs = os.clock(), 2000
  for _ = 1, runs do auth.scramble("password", nonce) end
  print(string.format("%-40s %12.3f %s", "caching_sha2_password scramble", (os.clock() - started) / runs * 1000, "ms"))
else
  print("caching_sha2_password scramble: luasodium is not installed")
end
