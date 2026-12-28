-- The hot paths of the driver that need no server: the decoding of `DataRow` messages and of their values by type, the encoding of
-- `Bind` messages, and the SCRAM-SHA-256 key derivation (PBKDF2 over the HMAC of luasodium, 4096 iterations, run once per login).
-- ADR 0014: if the protocol code proves to be a bottleneck against the reference clients, the hot paths named there are the candidates
-- for a native accelerator. The end-to-end scenarios (`db-single`, `db-multiple`, `db-updates`) need the ORM and are not written yet.
-- Usage: lua packages/postgresql/benchmarks/protocol.lua   (from the repository root)
global <const> package, os, string, print, require, table, ipairs, math
for _, name in ipairs({ "core", "reactor", "json", "log", "net", "sql", "query", "postgresql" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end

local codecs = require("hecate.postgresql.codecs")
local messages = require("hecate.postgresql.messages")
local backend = require("hecate.postgresql.backend")
local crypto = require("hecate.postgresql.crypto")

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

local row_body = backend.data_row({ string.pack(">i4", 42), "hello world", string.pack(">d", 2.5), "2024-02-29", "12.50", false }):sub(6)
print(string.format("%-34s %12.0f %s", "decode DataRow (6 values)", rate(function() messages.decode("D", row_body) end), "ops/s"))

local raw = messages.decode("D", row_body)
local oids, formats = { 23, 25, 701, 1082, 1700, 25 }, { 1, 0, 1, 0, 0, 0 }
print(string.format("%-34s %12.0f %s", "decode the values of a row by type", rate(function()
  for i = 1, 6 do codecs.decode(oids[i], formats[i], raw[i]) end
end), "rows/s"))

local params = { 42, "hello world", 2.5 }
local param_oids = { 23, 25, 701 }
print(string.format("%-34s %12.0f %s", "encode and frame a Bind (3 parameters)", rate(function()
  local bytes, fmts = {}, {}
  for i = 1, 3 do bytes[i], fmts[i] = codecs.encode(params[i], param_oids[i]) end
  messages.bind("", "hecate_s1", fmts, bytes, { 1, 0, 1 })
end), "ops/s"))

if crypto.available() then
  local started = os.clock()
  local runs = 20
  for _ = 1, runs do crypto.pbkdf2_sha256("password", "saltsaltsaltsalt", 4096) end
  print(string.format("%-34s %12.2f %s", "PBKDF2-HMAC-SHA-256, 4096 iterations", (os.clock() - started) / runs * 1000, "ms"))
else
  print("PBKDF2: luasodium is not installed")
end
